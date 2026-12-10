use std::cell::{Ref, RefCell, RefMut};
use std::rc::{Rc, Weak};

/// Rc/RefCell wrapper.
///
/// Note. Run with:
///
///    cargo +nightly r --target=x86_64-unknown-linux-gnu -Zbuild-std -Zbuild-std-features=core/debug_refcell
///
/// to see original borrowing place on panic.
///
/// Change target if you are not on Linux. See https://doc.rust-lang.org/nightly/rustc/platform-support.html
/// for the list of all possible targets.
#[derive(Default, Debug, PartialEq, Eq)]
#[must_use]
pub struct Rf<T>(Rc<RefCell<T>>);

impl<T> Rf<T> {
    #[inline]
    pub fn new(value: T) -> Self {
        Self(Rc::new(RefCell::new(value)))
    }

    #[track_caller]
    #[inline]
    pub fn as_ref(&self) -> Ref<'_, T> {
        self.0.borrow()
    }

    #[track_caller]
    #[inline]
    pub fn as_mut(&self) -> RefMut<'_, T> {
        self.0.borrow_mut()
    }

    /// Whether both handles share one value.
    #[inline]
    pub fn ptr_eq(&self, other: &Self) -> bool {
        Rc::ptr_eq(&self.0, &other.0)
    }

    /// A handle that doesn't keep the value alive.
    #[inline]
    pub fn downgrade(&self) -> WeakRf<T> {
        WeakRf(Rc::downgrade(&self.0))
    }
}

/// Non-owning [`Rf`] handle, for links that would otherwise form a cycle.
#[derive(Debug)]
#[must_use]
pub struct WeakRf<T>(Weak<RefCell<T>>);

impl<T> WeakRf<T> {
    /// The value, or `None` once every [`Rf`] to it is gone.
    #[inline]
    pub fn upgrade(&self) -> Option<Rf<T>> {
        self.0.upgrade().map(Rf)
    }
}

// Not derived, for the same reason as `Clone` for `Rf`.
impl<T> Clone for WeakRf<T> {
    fn clone(&self) -> Self {
        WeakRf(self.0.clone())
    }
}

impl<T> From<T> for Rf<T> {
    fn from(value: T) -> Self {
        Self::new(value)
    }
}

// Note: Using #[derive(Clone)] doesn't quite work correctly, because the Rust
// compiler erroneously expects T to also implement Clone, and that isn't
// always possible.
//
// See https://github.com/rust-lang/rust/issues/41481
impl<T> Clone for Rf<T> {
    fn clone(&self) -> Self {
        Rf(self.0.clone())
    }
}
