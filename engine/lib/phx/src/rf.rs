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

    /// Whether both are the same value (not merely equal ones).
    #[inline]
    pub fn ptr_eq(&self, other: &Rf<T>) -> bool {
        Rc::ptr_eq(&self.0, &other.0)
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

    /// A reference that does not keep the value alive: for a back link (a
    /// child's parent), so a tree of `Rf`s is no reference cycle and is
    /// freed when its root is dropped.
    #[inline]
    pub fn downgrade(&self) -> WeakRf<T> {
        WeakRf(Rc::downgrade(&self.0))
    }

    #[cfg(test)]
    #[inline]
    pub(crate) fn strong_count(&self) -> usize {
        Rc::strong_count(&self.0)
    }
}

/// A [`Rf`] that does not keep its value alive (see [`Rf::downgrade`]).
#[derive(Debug)]
pub struct WeakRf<T>(Weak<RefCell<T>>);

impl<T> WeakRf<T> {
    /// The value, while something else still holds it.
    #[inline]
    pub fn upgrade(&self) -> Option<Rf<T>> {
        self.0.upgrade().map(Rf)
    }
}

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
