use std::sync::Arc;
use std::time::Duration;

use crossbeam::channel::{Receiver, RecvTimeoutError, Sender, TryRecvError, unbounded};
use tracing::debug;

use super::{TaskId, TaskQueueError, WorkerInData, WorkerInstance, WorkerOutData};

const RECEIVE_TIMEOUT: Duration = Duration::from_millis(500);

pub trait WorkerBase {
    fn name(&self) -> &str;

    fn tasks_in_work(&self) -> usize;

    fn tasks_waiting(&self) -> usize;

    fn tasks_in_progress(&self) -> usize;

    fn tasks_ready(&self) -> usize;

    /// Checks if the associated worker thread has finished running its main function.
    fn is_finished(&self) -> bool;

    /// Send stop signal to the worker thread.
    fn stop(&self) -> Result<(), TaskQueueError>;
}

/// Worker thread template.
pub struct Worker<IN, OUT> {
    name: String,
    next_task_id: TaskId,
    tasks_in_work: usize,

    /// Declared before the channels, so it drops first: dropping an instance joins its thread,
    /// which can still drain its queue and send results while both channels are alive.
    instances: Vec<WorkerInstance>,

    in_sender: Sender<WorkerInData<IN>>,
    out_receiver: Receiver<WorkerOutData<OUT>>,
}

impl<IN: Send + 'static, OUT: Send + 'static> Worker<IN, OUT> {
    /// Creates custom worker.
    /// Runs function in a separate thread of each instance. The function must return once it
    /// receives [`WorkerInData::Stop`]: stopping and dropping the worker wait for it to.
    pub fn new<F>(name: &str, instances_count: usize, f: F) -> Self
    where
        F: Fn(Receiver<WorkerInData<IN>>, Sender<WorkerOutData<OUT>>) -> Result<(), TaskQueueError>,
        F: Send + Sync + 'static,
    {
        let (in_sender, in_receiver) = unbounded();
        let (out_sender, out_receiver) = unbounded();

        debug!("Starting worker: {name:?}");

        let mut instances = Vec::with_capacity(instances_count);

        let f_arc = Arc::new(f);

        for instance_id in 0..instances_count {
            let instance = WorkerInstance::new(
                instance_id,
                name,
                in_receiver.clone(),
                out_sender.clone(),
                f_arc.clone(),
            );

            instances.push(instance);
        }

        debug!("Worker {name:?} was successfully started");

        Self {
            name: name.into(),
            next_task_id: 0,
            tasks_in_work: 0,
            instances,

            in_sender,
            out_receiver,
        }
    }

    /// Create function based native worker.
    /// Wraps provided function in a loop and run it in a separate thread of each instance.
    /// Reads data from the input stream, calls function with it,[Engine Workers](../engine/lib/phx/src/engine/task_queue/README.md) and sends result into the output stream.
    pub fn new_native<F>(name: &str, instances_count: usize, f: F) -> Self
    where
        F: Fn(IN) -> OUT,
        F: Send + Sync + 'static,
    {
        let worker_name = name.to_string();
        Self::new(name, instances_count, move |in_receiver, out_sender| {
            debug!("Worker {worker_name:?} started");
            loop {
                let res: Result<_, _> = in_receiver.recv_timeout(RECEIVE_TIMEOUT);
                match res {
                    Ok(in_data) => {
                        let data = match in_data {
                            WorkerInData::Ping => WorkerOutData::Pong,
                            WorkerInData::Data(task_id, data) => {
                                debug!("Worker {worker_name:?} received task {task_id}");
                                WorkerOutData::Data(task_id, f(data))
                            }
                            WorkerInData::Stop => {
                                debug!("Worker {worker_name:?} received stop signal");
                                break;
                            }
                        };

                        if out_sender.send(data).is_err() {
                            return Err(TaskQueueError::ThreadError(format!(
                                "Cannot send data to the worker {worker_name:?}"
                            )));
                        }
                    }
                    Err(err) => match err {
                        RecvTimeoutError::Timeout => continue,
                        RecvTimeoutError::Disconnected => {
                            return Err(TaskQueueError::ThreadError(format!(
                                "Worker {worker_name:?} is disconnected"
                            )));
                        }
                    },
                }
            }
            debug!("Worker {worker_name:?} stopped");
            Ok(())
        })
    }

    /// Send a task to the worker thread.
    pub fn send(&mut self, data: IN) -> Result<TaskId, TaskQueueError> {
        let task_id = self.next_task_id;

        self.in_sender
            .send(WorkerInData::Data(task_id, data))
            .map_err(|_| {
                TaskQueueError::ThreadError(format!(
                    "Cannot send data to the worker: {:?}",
                    self.name
                ))
            })?;

        self.tasks_in_work += 1;

        self.next_task_id += 1;

        Ok(task_id)
    }

    /// Get result from the worker thread if any. Never blocks.
    pub fn recv(&mut self) -> Result<Option<(TaskId, OUT)>, TaskQueueError> {
        match self.out_receiver.try_recv() {
            Ok(out_data) => Ok(self.handle_out_data(out_data)),
            Err(TryRecvError::Empty) => Ok(None),
            Err(TryRecvError::Disconnected) => Err(self.disconnected_error()),
        }
    }

    /// Get result from the worker thread, waiting up to `timeout` for one to become ready.
    pub fn recv_timeout(
        &mut self,
        timeout: Duration,
    ) -> Result<Option<(TaskId, OUT)>, TaskQueueError> {
        match self.out_receiver.recv_timeout(timeout) {
            Ok(out_data) => Ok(self.handle_out_data(out_data)),
            Err(RecvTimeoutError::Timeout) => Ok(None),
            Err(RecvTimeoutError::Disconnected) => Err(self.disconnected_error()),
        }
    }

    fn handle_out_data(&mut self, out_data: WorkerOutData<OUT>) -> Option<(TaskId, OUT)> {
        match out_data {
            WorkerOutData::Pong => None,
            WorkerOutData::Data(task_id, data) => {
                self.tasks_in_work = self.tasks_in_work.saturating_sub(1);
                Some((task_id, data))
            }
        }
    }

    fn disconnected_error(&self) -> TaskQueueError {
        TaskQueueError::ThreadError(format!("Worker thread {:?} is disconnected", self.name))
    }
}

/// Sends every instance a stop signal before the instances are dropped, which joins their
/// threads: without it, dropping a worker that was never stopped waits forever on threads that
/// are still waiting for input. Tasks already queued are run first. Failing sends are ignored,
/// they only mean the instances have already exited.
impl<IN, OUT> Drop for Worker<IN, OUT> {
    fn drop(&mut self) {
        for _ in 0..self.instances.len() {
            let _ = self.in_sender.send(WorkerInData::Stop);
        }
    }
}

/// Tasks being executed right now. The channel lengths are read without synchronisation
/// with the workers, so the sum can transiently exceed `in_work`: never underflow.
fn in_progress(in_work: usize, waiting: usize, ready: usize) -> usize {
    in_work.saturating_sub(waiting.saturating_add(ready))
}

impl<IN, OUT> WorkerBase for Worker<IN, OUT> {
    fn name(&self) -> &str {
        &self.name
    }

    fn tasks_in_work(&self) -> usize {
        self.tasks_in_work
    }

    fn tasks_waiting(&self) -> usize {
        self.in_sender.len()
    }

    fn tasks_in_progress(&self) -> usize {
        in_progress(self.tasks_in_work, self.tasks_waiting(), self.tasks_ready())
    }

    fn tasks_ready(&self) -> usize {
        self.out_receiver.len()
    }

    /// Checks if the associated worker thread has finished running its main function.
    fn is_finished(&self) -> bool {
        self.instances.iter().all(|instance| instance.is_finished())
    }

    /// Send stop signal to the worker thread.
    fn stop(&self) -> Result<(), TaskQueueError> {
        // send stop signal as many times as there are instances, so each instance receives one
        for _ in 0..self.instances.len() {
            self.in_sender.send(WorkerInData::Stop).map_err(|_| {
                TaskQueueError::ThreadError(format!(
                    "Cannot send stop message to worker {}. Channel is disconnected",
                    self.name
                ))
            })?;
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use std::time::{Duration, Instant};

    use test_log::test;

    use super::{RECEIVE_TIMEOUT, Worker};
    use crate::engine::WorkerBase;

    #[test]
    fn test_worker_new_native() {
        let mut worker: Worker<String, String> = Worker::new_native("TestWorker", 1, |in_data| {
            std::thread::sleep(Duration::from_millis(300));
            in_data
        });

        assert_eq!("TestWorker", worker.name());

        let task_id = worker.send("TestData".into()).expect("Cannot send task");

        // The instance may take the task at any moment, so it counts as waiting or in progress.
        assert_eq!(1, worker.tasks_in_work(), "Tasks in work");
        assert!(worker.tasks_waiting() <= 1, "Tasks waiting");
        assert!(worker.tasks_in_progress() <= 1, "Tasks in progress");

        let (result_task_id, result_data) = worker
            .recv_timeout(Duration::from_secs(5))
            .expect("Cannot receive task result")
            .expect("Task result is not ready");

        assert_eq!(task_id, result_task_id, "Task id is different");
        assert_eq!("TestData", result_data, "Task result data");

        assert_eq!(0, worker.tasks_in_work(), "Tasks in work");
        assert_eq!(0, worker.tasks_waiting(), "Tasks waiting");
        assert_eq!(0, worker.tasks_in_progress(), "Tasks in progress");
        assert_eq!(0, worker.tasks_ready(), "Tasks ready");

        worker.stop().expect("Cannot stop worker");

        let start = Instant::now();
        while !worker.is_finished() && start.elapsed() < Duration::from_secs(5) {
            std::thread::sleep(Duration::from_millis(10));
        }
        assert!(worker.is_finished());
    }

    #[test]
    fn test_drop_without_stop_finishes() {
        let (done_sender, done_receiver) = crossbeam::channel::bounded(1);
        std::thread::spawn(move || {
            let mut worker: Worker<u32, u32> = Worker::new_native("TestDrop", 2, |d| d);
            worker.send(1).expect("Cannot send task");
            drop(worker);
            let _ = done_sender.send(());
        });
        // Well past the instances' receive timeout: a drop that waits on them never finishes.
        done_receiver
            .recv_timeout(RECEIVE_TIMEOUT * 4)
            .expect("Dropping a worker that was not stopped hangs");
    }

    #[test]
    fn test_recv_does_not_block() {
        let mut worker: Worker<String, String> = Worker::new_native("TestNoBlock", 1, |d| d);
        let start = std::time::Instant::now();
        for _ in 0..100 {
            assert!(worker.recv().expect("recv").is_none());
        }
        assert!(
            start.elapsed() < Duration::from_millis(100),
            "recv blocked: {:?}",
            start.elapsed()
        );
        worker.stop().expect("Cannot stop worker");
    }

    #[test]
    fn test_in_progress_never_underflows() {
        assert_eq!(0, super::in_progress(0, 1, 0));
        assert_eq!(0, super::in_progress(1, 1, 1));
        assert_eq!(0, super::in_progress(2, usize::MAX, 5));
        assert_eq!(2, super::in_progress(5, 2, 1));
    }

    #[test]
    fn test_tasks_in_progress_accounting_under_load() {
        let mut worker: Worker<u32, u32> = Worker::new_native("TestAcct", 2, |d| {
            std::thread::sleep(Duration::from_millis(1));
            d
        });
        for i in 0..200 {
            worker.send(i).unwrap();
            // must never panic (debug build overflow checks) while workers race with us
            let _ = worker.tasks_in_progress();
        }
        let mut got = 0;
        while got < 200 {
            let _ = worker.tasks_in_progress();
            if worker
                .recv_timeout(Duration::from_secs(5))
                .unwrap()
                .is_some()
            {
                got += 1;
            }
        }
        assert_eq!(0, worker.tasks_in_work());
        worker.stop().unwrap();
    }
}
