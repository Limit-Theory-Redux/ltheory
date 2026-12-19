#![allow(unsafe_code)] // TODO: remove

use luajit_ffi_gen::luajit_ffi;

#[allow(dead_code)]
mod helpers;
use helpers::*;

#[derive(Default)]
pub struct BoxTest {
    val_primitive: u32,
    val_managed: ManagedData,
    val_copyable: CopyableData,
}

#[allow(clippy::boxed_local)]
#[luajit_ffi(gen_dir = "./tests/out/ffi_gen", meta_dir = "./tests/out/ffi_meta")]
impl BoxTest {
    // Primitve types.

    pub fn set_primitive(&mut self, val: Box<u32>) {
        self.val_primitive = *val;
    }

    pub fn get_primitive(&self) -> Box<u32> {
        Box::new(self.val_primitive)
    }

    // Managed custom type.

    pub fn set_managed(&mut self, val: Box<ManagedData>) {
        self.val_managed = *val;
    }

    pub fn get_managed(&self) -> Box<ManagedData> {
        Box::new(self.val_managed.clone())
    }

    // Copyable custom type.

    pub fn set_copyable(&mut self, val: Box<CopyableData>) {
        self.val_copyable = *val;
    }

    pub fn get_copyable(&self) -> Box<CopyableData> {
        Box::new(self.val_copyable)
    }

    // Strings are not supported.
}

#[test]
fn test_primitives() {
    let mut t = BoxTest::default();

    unsafe {
        BoxTest_SetPrimitive(&raw mut t, Some(Box::new(6)));
        assert_eq!(*BoxTest_GetPrimitive(&raw const t), 6);
    }
}

#[test]
fn test_custom_managed() {
    let mut t = BoxTest::default();

    unsafe {
        BoxTest_SetManaged(&raw mut t, Some(Box::new(ManagedData::new(6))));
        assert_eq!(BoxTest_GetManaged(&raw const t).val, 6);
    }
}

#[test]
fn test_custom_copyable() {
    let mut t = BoxTest::default();

    unsafe {
        BoxTest_SetCopyable(&raw mut t, Some(Box::new(CopyableData::new(6))));
        assert_eq!(BoxTest_GetCopyable(&raw const t).val, 6);
    }
}
