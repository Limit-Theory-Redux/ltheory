#![allow(unsafe_code)] // TODO: remove

use luajit_ffi_gen::luajit_ffi;

#[allow(dead_code)]
mod helpers;
use helpers::*;

pub struct SomeStruct;

#[luajit_ffi(
    name = "Renamed_Struct",
    gen_dir = "./tests/out/ffi_gen",
    meta_dir = "./tests/out/ffi_meta"
)]
impl SomeStruct {}

#[derive(Default)]
pub struct PlainTest {
    val_u32: u32,
    val_f32: f32,
    val_str: String,
    val_managed: ManagedData,
    val_copyable: CopyableData,
}

#[luajit_ffi(gen_dir = "./tests/out/ffi_gen", meta_dir = "./tests/out/ffi_meta")]
impl PlainTest {
    pub fn func1(&self) {}
    pub fn func2(&mut self) {}

    // Some functions we want to be private to Rust, but exposed to Lua.
    fn private_func1(&self) {}

    #[bind(name = "FUNC3")]
    pub fn func3() {}

    // Primitives.

    pub fn set_u32(&mut self, val: u32) {
        self.val_u32 = val;
    }

    pub fn get_u32(&self) -> u32 {
        self.val_u32
    }

    pub fn set_f32_ref(&mut self, val: &f32) {
        self.val_f32 = *val;
    }

    pub fn get_f32(&self) -> f32 {
        self.val_f32
    }

    pub fn get_u32_ref(&self) -> &u32 {
        &self.val_u32
    }

    pub fn get_u32_mut(&mut self) -> &mut u32 {
        &mut self.val_u32
    }

    // Managed custom type.

    pub fn set_managed(&mut self, val: ManagedData) {
        self.val_managed = val;
    }

    pub fn set_managed_ref(&mut self, val: &ManagedData) {
        self.val_managed = val.clone();
    }

    pub fn set_managed_mut(&mut self, val: &mut ManagedData) {
        self.val_managed = val.clone();
        *val = ManagedData::default();
    }

    pub fn get_managed(&self) -> ManagedData {
        self.val_managed.clone()
    }

    #[bind(out_param = true)]
    pub fn get_managed_via_out_param(&self) -> ManagedData {
        self.val_managed.clone()
    }

    pub fn get_managed_ref(&self) -> &ManagedData {
        &self.val_managed
    }

    pub fn get_managed_mut(&mut self) -> &mut ManagedData {
        &mut self.val_managed
    }

    // Copyable custom type.

    pub fn set_copyable(&mut self, val: CopyableData) {
        self.val_copyable = val;
    }

    pub fn set_copyable_ref(&mut self, val: &CopyableData) {
        self.val_copyable = *val;
    }

    pub fn set_copyable_mut(&mut self, val: &mut CopyableData) {
        self.val_copyable = *val;
        *val = CopyableData::default();
    }

    pub fn get_copyable(&self) -> CopyableData {
        self.val_copyable
    }

    #[bind(out_param = true)]
    pub fn get_copyable_via_out_param(&self) -> CopyableData {
        self.val_copyable
    }

    pub fn get_copyable_ref(&self) -> &CopyableData {
        &self.val_copyable
    }

    pub fn get_copyable_mut(&mut self) -> &mut CopyableData {
        &mut self.val_copyable
    }

    // String.

    pub fn set_str(&mut self, val: &str) {
        self.val_str = val.into();
    }

    pub fn set_string(&mut self, val: String) {
        self.val_str = val;
    }

    pub fn set_string_ref(&mut self, val: &String) {
        self.val_str = val.into();
    }

    pub fn get_str(&self) -> &str {
        &self.val_str
    }

    pub fn get_string(&self) -> String {
        self.val_str.clone()
    }

    pub fn get_string_ref(&self) -> &String {
        &self.val_str
    }
}

#[test]
fn test_functions() {
    let t = PlainTest::default();
    let mut t2 = PlainTest::default();

    t.func1();
    t2.func2();
    PlainTest::func3();

    unsafe {
        PlainTest_Func1(&raw const t);
        PlainTest_Func2(&raw mut t2);
        PlainTest_PrivateFunc1(&raw const t);
        PlainTest_FUNC3();
    }
}

#[test]
fn test_primitives() {
    let mut t = PlainTest::default();

    unsafe {
        PlainTest_SetU32(&raw mut t, 33);
        assert_eq!(PlainTest_GetU32(&raw const t), 33);

        PlainTest_SetU32(&raw mut t, 44);
        assert_eq!(*PlainTest_GetU32Ref(&raw const t), 44);

        {
            let inner_ref = PlainTest_GetU32Mut(&raw mut t);
            *inner_ref = 55;
        }
        assert_eq!(PlainTest_GetU32(&raw const t), 55);

        PlainTest_SetF32Ref(&raw mut t, &33.0);
        assert_eq!(PlainTest_GetF32(&raw const t), 33.0);
    }
}

#[test]
fn test_managed() {
    let mut t = PlainTest::default();

    unsafe {
        PlainTest_SetManaged(&raw mut t, Some(Box::new(ManagedData::new(5))));
        assert_eq!(t.val_managed.val, 5);

        let mut data = ManagedData::new(9);
        PlainTest_SetManagedMut(&raw mut t, &raw mut data);
        assert_eq!(PlainTest_GetManaged(&raw const t).val, 9);

        let data = ManagedData::new(7);
        PlainTest_SetManagedRef(&raw mut t, &raw const data);
        assert_eq!(PlainTest_GetManagedRef(&raw const t).val, 7);

        PlainTest_SetManaged(&raw mut t, Some(Box::new(ManagedData::new(11))));
        let mut result = ManagedData::default();
        PlainTest_GetManagedViaOutParam(&raw const t, &raw mut result);
        assert_eq!(result.val, 11);

        let inner_ref = PlainTest_GetManagedMut(&raw mut t);
        inner_ref.val = 13;
        assert_eq!(t.val_managed.val, 13);
    }
}

#[test]
fn test_copyable() {
    let mut t = PlainTest::default();

    unsafe {
        PlainTest_SetCopyable(&raw mut t, CopyableData::new(5));
        assert_eq!(t.val_copyable.val, 5);

        let mut data = CopyableData::new(9);
        PlainTest_SetCopyableMut(&raw mut t, &raw mut data);
        assert_eq!(PlainTest_GetCopyable(&raw const t).val, 9);

        let data = CopyableData::new(7);
        PlainTest_SetCopyableRef(&raw mut t, &raw const data);
        assert_eq!(PlainTest_GetCopyableRef(&raw const t).val, 7);

        PlainTest_SetCopyable(&raw mut t, CopyableData::new(11));
        let mut result = CopyableData::default();
        PlainTest_GetCopyableViaOutParam(&raw const t, &raw mut result);
        assert_eq!(result.val, 11);

        let inner_ref = PlainTest_GetCopyableMut(&raw mut t);
        inner_ref.val = 13;
        assert_eq!(t.val_copyable.val, 13);
    }
}

#[test]
fn test_strings() {
    use std::ffi::CString;

    use internal::ConvertIntoString;

    let mut t = PlainTest::default();

    let str_data1 = CString::new("hello").unwrap();
    let str_data2 = CString::new("world").unwrap();
    let str_data3 = CString::new("test").unwrap();

    unsafe {
        let data = PlainTest_GetStr(&raw const t);
        assert_eq!(t.val_str, data.as_str());
        assert_eq!("", data.as_str());

        PlainTest_SetStr(&raw mut t, str_data1.as_ptr());
        assert_eq!(t.val_str, str_data1.to_str().unwrap());

        let data = PlainTest_GetStr(&raw const t);
        assert_eq!(t.val_str, data.as_str());

        PlainTest_SetString(&raw mut t, str_data2.as_ptr());
        assert_eq!(t.val_str, str_data2.to_str().unwrap());

        let data = PlainTest_GetString(&raw const t);
        assert_eq!(t.val_str, data.as_str());

        PlainTest_SetStringRef(&raw mut t, str_data3.as_ptr());
        assert_eq!(t.val_str, str_data3.to_str().unwrap());

        let data = PlainTest_GetStringRef(&raw const t);
        assert_eq!(t.val_str, data.as_str());
    }
}

// Nil from Lua where a method needs a value: a panic that names the function
// and the argument (in the game, an engine error with the Lua traceback),
// where the wrapper used to take a null reference.

#[test]
#[should_panic(expected = "PlainTest_Func1: 'self' is nil")]
fn test_nil_self_panics() {
    unsafe {
        PlainTest_Func1(std::ptr::null());
    }
}

#[test]
#[should_panic(expected = "PlainTest_Func2: 'self' is nil")]
fn test_nil_mutable_self_panics() {
    unsafe {
        PlainTest_Func2(std::ptr::null_mut());
    }
}

#[test]
#[should_panic(expected = "PlainTest_SetManagedRef: 'val' is nil")]
fn test_nil_reference_argument_panics() {
    let mut t = PlainTest::default();

    unsafe {
        PlainTest_SetManagedRef(&raw mut t, std::ptr::null());
    }
}

#[test]
#[should_panic(expected = "PlainTest_SetManagedMut: 'val' is nil")]
fn test_nil_mutable_reference_argument_panics() {
    let mut t = PlainTest::default();

    unsafe {
        PlainTest_SetManagedMut(&raw mut t, std::ptr::null_mut());
    }
}

#[test]
#[should_panic(expected = "PlainTest_SetManaged: 'val' is nil")]
fn test_nil_managed_value_panics() {
    let mut t = PlainTest::default();

    unsafe {
        PlainTest_SetManaged(&raw mut t, None);
    }
}

#[test]
#[should_panic(expected = "PlainTest_GetManagedViaOutParam: 'out' is nil")]
fn test_nil_out_parameter_panics() {
    let t = PlainTest::default();

    unsafe {
        PlainTest_GetManagedViaOutParam(&raw const t, std::ptr::null_mut());
    }
}

#[test]
fn test_freeing_nil_does_nothing() {
    unsafe {
        PlainTest_Free(None);
    }
}
