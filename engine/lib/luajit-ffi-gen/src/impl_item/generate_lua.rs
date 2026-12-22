use super::{ImplInfo, ParamInfo, TypeInfo, TypeRef, TypeVariant};
use crate::IDENT;
use crate::args::ImplAttrArgs;
use crate::ffi_generator::FFIGenerator;

impl ImplInfo {
    /// Generate Lua FFI file
    pub fn gen_lua_ffi(&self, attr_args: &ImplAttrArgs) {
        let module_name = attr_args.name().unwrap_or(self.name.as_ref());

        let mut ffi_gen = FFIGenerator::load(module_name);
        let is_managed = self.is_managed();

        // Generate metatype section only if there is at least one method with `self` parameter,
        // or clone parameter is set
        let gen_metatype = attr_args.is_clone() || is_managed;

        // Type declaration
        let is_opaque = !ffi_gen.has_type_decl() && attr_args.is_opaque() && gen_metatype;

        if is_opaque {
            ffi_gen.set_type_decl_opaque();
        }

        if !attr_args.typedef().is_empty() {
            ffi_gen.set_typedef(attr_args.typedef(), attr_args.forward_decl());
        }

        // Class definition
        self.write_class_defs(&mut ffi_gen, module_name);

        // C Definitions
        let (max_method_name_len, max_self_method_name_len) =
            self.write_c_defs(&mut ffi_gen, module_name, is_managed);

        // Global Symbol Table
        self.write_global_sym_table(&mut ffi_gen, module_name, max_method_name_len);

        if gen_metatype && attr_args.is_clone() {
            ffi_gen.set_mt_clone();
        }

        // Metatype for class instances
        if gen_metatype {
            // Add tostring implementation if declared
            if let Some(method) = self
                .methods
                .iter()
                .find(|method| method.bind_args.is_to_string())
            {
                ffi_gen.set_to_string_method(&method.as_ffi_name());
            }

            self.write_metatype(
                &mut ffi_gen,
                module_name,
                max_self_method_name_len,
                attr_args,
            );
        }

        ffi_gen.generate(attr_args.gen_dir(), attr_args.meta_dir());
    }

    fn write_class_defs(&self, ffi_gen: &mut FFIGenerator, module_name: &str) {
        if !ffi_gen.has_class_definitions() {
            ffi_gen.add_class_definition("-- AUTO GENERATED. DO NOT MODIFY!".to_string());
            ffi_gen.add_class_definition("---@meta\n".to_string());

            self.doc
                .iter()
                .for_each(|d| ffi_gen.add_class_definition(format!("-- {d}")));
            ffi_gen.add_class_definition(format!("---@class (exact) {module_name}"));
            ffi_gen.add_class_definition(format!("{module_name} = {{}}\n"));
        }

        self.methods
            .iter()
            .filter(|method| method.bind_args.gen_lua_ffi() && method.bind_args.gen_meta())
            .for_each(|method| {
                let (directives, docs): (_, Vec<_>) = method.doc.iter().partition(|d| {
                    if d.len() > 1 {
                        let mut chars = d.chars();

                        chars.next().unwrap() == '@' && chars.next().unwrap().is_alphabetic()
                    } else {
                        false
                    }
                });

                // Add user defined method documentation
                docs.into_iter()
                    .for_each(|d| ffi_gen.add_class_definition(format!("-- {d}")));

                let has_overload = directives.iter().any(|d| d.contains("@overload"));
                let mut params: Vec<_> = method
                    .params
                    .iter()
                    .flat_map(|param| {
                        let ffi_name = param.as_ffi_name();
                        let mut params = vec![ffi_name.clone()];

                        // If this is a slice or array, we need to additionally generate a "size" parameter.
                        match &param.ty {
                            TypeInfo::Slice { .. } | TypeInfo::Array { .. } => {
                                params.push(format!("{ffi_name}_size"))
                            }
                            _ => {}
                        }
                        params
                    })
                    .collect();

                if !has_overload {
                    // Add method signature documentation
                    method.params.iter().for_each(|param| {
                        ffi_gen.add_class_definition(format!(
                            "---@param {} {}",
                            param.as_ffi_name(),
                            param.ty.get_luals_param_annotation(module_name)
                        ));

                        // If this is a slice or array, we need to additionally generate a "size" parameter.
                        match &param.ty {
                            TypeInfo::Slice { .. } | TypeInfo::Array { .. } => {
                                ffi_gen.add_class_definition(format!(
                                    "---@param {}_size {}",
                                    param.as_ffi_name(),
                                    TypeVariant::USize.get_luals_param_annotation(module_name)
                                ));
                            }
                            _ => {}
                        }
                    });

                    if let Some(ret) = &method.ret {
                        if method.bind_args.gen_out_param() && !allocates_out(method, module_name) {
                            ffi_gen.add_class_definition(format!(
                                "---@param result {} [out]",
                                ret.get_luals_annotation(module_name)
                            ));

                            params.push("result".into());
                        } else {
                            ffi_gen.add_class_definition(format!(
                                "---@return {}",
                                ret.get_luals_annotation(module_name)
                            ));
                        }
                    }
                }

                // Add user defined Lua LSP directives
                directives
                    .into_iter()
                    .for_each(|d| ffi_gen.add_class_definition(format!("---{d}")));

                if method.self_param.is_some() {
                    ffi_gen.add_class_definition(format!(
                        "function {module_name}:{}({}) end\n",
                        method.as_ffi_var(),
                        params.join(", ")
                    ));
                } else {
                    let mut field_params: Vec<String> = Vec::new();
                    for param in &method.params {
                        field_params.push(format!(
                            "{}: {}",
                            param.as_ffi_name(),
                            param.ty.get_luals_param_annotation(module_name)
                        ));
                        match &param.ty {
                            TypeInfo::Slice { .. } | TypeInfo::Array { .. } => {
                                field_params.push(format!(
                                    "{}_size: {}",
                                    param.as_ffi_name(),
                                    TypeVariant::USize.get_luals_param_annotation(module_name)
                                ));
                            }
                            _ => {}
                        }
                    }
                    let ret_suffix = if let Some(ret) = &method.ret {
                        if method.bind_args.gen_out_param() && !allocates_out(method, module_name) {
                            field_params
                                .push(format!("result: {}", ret.get_luals_annotation(module_name)));
                            String::new()
                        } else {
                            format!(": {}", ret.get_luals_annotation(module_name))
                        }
                    } else {
                        String::new()
                    };
                    ffi_gen.add_class_field(format!(
                        "---@field {} fun({}){}",
                        method.as_ffi_name(),
                        field_params.join(", "),
                        ret_suffix
                    ));
                    ffi_gen.add_class_definition(format!(
                        "function {module_name}.{}({}) end\n",
                        method.as_ffi_name(),
                        params.join(", ")
                    ));
                }
            });
    }

    fn write_c_defs(
        &self,
        ffi_gen: &mut FFIGenerator,
        module_name: &str,
        is_managed: bool,
    ) -> (usize, usize) {
        if ffi_gen.has_c_definitions() {
            ffi_gen.add_c_definition("");
        }

        // For managed types, we add 'void Free' method
        let mut max_method_name_len = if is_managed { "void".len() } else { 0 };
        let mut max_self_method_name_len = max_method_name_len;
        let mut max_ret_len = if is_managed { "Free".len() } else { 0 };

        // Calculate max len of method return parameters and method names to use them in formatting
        self.methods
            .iter()
            .filter(|method| method.bind_args.gen_lua_ffi())
            .for_each(|method| {
                let len = if !method.bind_args.gen_out_param()
                    && let Some(ret_ty) = &method.ret
                {
                    ret_ty.as_ffi(module_name).1.len()
                } else {
                    "void".len()
                };

                max_ret_len = std::cmp::max(max_ret_len, len);
                max_method_name_len =
                    std::cmp::max(max_method_name_len, method.as_ffi_name().len());

                if method.self_param.is_some() {
                    max_self_method_name_len =
                        std::cmp::max(max_self_method_name_len, method.as_ffi_name().len());
                }
            });

        if is_managed {
            ffi_gen.add_c_definition(format!(
                "{IDENT}{IDENT}{IDENT}{:<2$} {module_name}_{:<3$} ({module_name}*);",
                "void", "Free", max_ret_len, max_method_name_len
            ));
        }

        self
            .methods
            .iter()
            .filter(|method| method.bind_args.gen_lua_ffi())
            .for_each(|method| {
                let method_name = method.as_ffi_name();

                let ret_ty_str =  if !method.bind_args.gen_out_param()
                    && let Some(ret_ty) = &method.ret
                {
                    ret_ty.as_ffi(module_name).1
                } else {
                    "void".into()
                };

                let mut params_str: Vec<_> = method
                    .params
                    .iter()
                    .flat_map(|param| self.get_c_ffi_param(module_name, param))
                    .collect();

                if method.bind_args.gen_out_param() && let Some(ret_ty) = &method.ret {
                    let ret_ffi = ret_ty.as_ffi(module_name).1;
                    let ret_param = match ret_ty {
                        TypeInfo::Plain { is_ref, ty } => {
                            match ty {
                                TypeVariant::Custom(_)
                                    if !ty.is_copyable(&self.name) && *is_ref == TypeRef::Value => {
                                        // If we have a non-copyable type that's not boxed, optional or a ref,
                                        // we don't need to return it as a pointer as it's already a pointer.
                                        format!("{ret_ffi} out")
                                    },
                                _ => {
                                    format!("{ret_ffi}* out")
                                }
                            }
                        }
                        _ => {
                            format!("{ret_ffi}* out")
                        }
                    };
                    params_str.push(ret_param);
                }

                let self_str = if let Some(self_type) = &method.self_param {
                    let const_str = if !self_type.is_mutable { " const" } else { "" };

                    if params_str.is_empty() {
                        format!("{module_name}{const_str}*")
                    } else {
                        format!("{module_name}{const_str}*, ")
                    }
                } else {
                    "".into()
                };

                ffi_gen.add_c_definition(format!(
                    "{IDENT}{IDENT}{IDENT}{ret_ty_str:<1$} {module_name}_{method_name:<2$} ({self_str}{});",
                    params_str.join(", "),
                    max_ret_len,
                    max_method_name_len
                )
                );
            });

        // Return max len of the method names (all and self only) to avoid recalculation in the next step
        (max_method_name_len, max_self_method_name_len)
    }

    fn get_c_ffi_param(&self, module_name: &str, param: &ParamInfo) -> Vec<String> {
        if let TypeInfo::Function { .. } = &param.ty {
            // Function pointers in C have the param name inside the type signature, just get
            // the type without the name.
            return vec![param.ty.as_ffi(module_name).1];
        }

        let mut params = vec![format!(
            "{} {}",
            param.ty.as_ffi(module_name).1,
            param.as_ffi_name()
        )];

        // If this is a slice or array, we need to additionally generate a "size" parameter.
        match &param.ty {
            TypeInfo::Slice { .. } | TypeInfo::Array { .. } => params.push(format!(
                "{} {}_size",
                TypeVariant::USize.as_ffi(module_name).1,
                param.as_ffi_name()
            )),
            _ => {}
        }

        params
    }

    fn write_global_sym_table(
        &self,
        ffi_gen: &mut FFIGenerator,
        module_name: &str,
        max_method_name_len: usize,
    ) {
        if ffi_gen.has_global_symbols() {
            ffi_gen.add_global_symbol("");
        }

        self.methods
            .iter()
            .filter(|method| method.bind_args.gen_lua_ffi() && method.self_param.is_none())
            .for_each(|method| {
                write_method_map(
                    &format!("{IDENT}{IDENT}{IDENT}"),
                    &format!("{:<1$}", method.as_ffi_name(), max_method_name_len),
                    method,
                    module_name,
                    |value| ffi_gen.add_global_symbol(value),
                );
            });
    }

    fn write_metatype(
        &self,
        ffi_gen: &mut FFIGenerator,
        module_name: &str,
        max_self_method_name_len: usize,
        attr_args: &ImplAttrArgs,
    ) {
        let max_method_name_len = if attr_args.is_clone() {
            std::cmp::max(max_self_method_name_len, "clone".len())
        } else {
            max_self_method_name_len
        };

        // Add clone method if requested
        if attr_args.is_clone() {
            ffi_gen.add_metatype(format!(
                "{IDENT}{IDENT}{IDENT}{IDENT}{0:<1$} = function(x) return {module_name}_t(x) end,",
                "clone", max_method_name_len
            ));
        }

        self.methods
            .iter()
            .filter(|method| method.bind_args.gen_lua_ffi() && method.self_param.is_some())
            .for_each(|method| {
                write_method_map(
                    &format!("{IDENT}{IDENT}{IDENT}{IDENT}"),
                    &format!("{:<1$}", method.as_ffi_var(), max_method_name_len),
                    method,
                    module_name,
                    |value| ffi_gen.add_metatype(value),
                );
            });
    }
}

/// Whether the Lua wrapper allocates a method's out parameter itself: an out parameter of the module's own type.
/// The Lua API then stays `local q = Quat.FromEuler(...)` while C returns nothing by value: LuaJIT doesn't compile
/// calls of C functions that return a struct, and the value stays a Lua allocation, freed without a finalizer.
fn allocates_out(method: &super::MethodInfo, module_name: &str) -> bool {
    method.bind_args.gen_out_param()
        && matches!(&method.ret, Some(TypeInfo::Plain { is_ref: TypeRef::Value, ty: TypeVariant::Custom(name) })
            if name == "Self" || name == module_name)
}

fn write_method_map<F: FnMut(String)>(
    ident: &str,
    mapped_method: &str,
    method: &super::MethodInfo,
    module_name: &str,
    mut writer: F,
) {
    let mut args = vec![];
    // list of the non-copyable arguments sent by value, to be removed from Lua GC
    let mut value_args = vec![];

    #[cfg(feature = "assert_ffi_input")]
    let mut nil_params = vec![];

    if method.self_param.is_some() {
        args.push("self".to_string());

        #[cfg(feature = "assert_ffi_input")]
        nil_params.push("self".to_string());
    }

    method.params.iter().for_each(|param_info| {
        args.push(param_info.as_ffi_name());
        // A slice or array is a pointer and a length in C (see the
        // declarations): the wrapper passes both on.
        if matches!(
            param_info.ty,
            TypeInfo::Slice { .. } | TypeInfo::Array { .. }
        ) {
            args.push(format!("{}_size", param_info.as_ffi_name()));
        }
        if let TypeInfo::Plain { is_ref, ty } = &param_info.ty
            && *is_ref == TypeRef::Value
            && !ty.is_copyable(module_name)
        {
            value_args.push(param_info.as_ffi_name());
        };

        #[cfg(feature = "assert_ffi_input")]
        if !param_info.ty.is_option() && param_info.ty.is_reference() {
            nil_params.push(param_info.as_ffi_name());
        }
    });

    let alloc_out = allocates_out(method, module_name);
    let params_str = args.join(", ");

    if method.bind_args.gen_out_param() {
        args.push("out".into());
    }

    let args_str = args.join(", ");

    if alloc_out {
        writer(format!("{ident}{mapped_method} = function({params_str})"));
        writer(format!("{ident}{IDENT}local out = {module_name}_t()"));
        writer(format!(
            "{ident}{IDENT}libphx.{module_name}_{}({args_str})",
            method.as_ffi_name(),
        ));
        writer(format!("{ident}{IDENT}return out"));
        writer(format!("{ident}end,"));
        return;
    }

    // TODO: refactor these nested ifs
    // Here, we want to package the return type in ffi.gc if we're returning a managed type by value.
    let gc_type = if !method.bind_args.gen_out_param() {
        if let Some(ret) = &method.ret {
            let ret_custom = match ret {
                TypeInfo::Plain { is_ref, ty } => {
                    if *is_ref == TypeRef::Value {
                        Some(ty)
                    } else {
                        None
                    }
                }
                TypeInfo::Option { is_ref, inner_ty } => {
                    if *is_ref == TypeRef::Value {
                        Some(inner_ty)
                    } else {
                        None
                    }
                }
                TypeInfo::Box { inner_ty } => Some(inner_ty),
                _ => None,
            };
            // A copy type (`Self` included) comes back by value: no free function to attach.
            ret_custom
                .filter(|ty| !ty.is_copyable(module_name))
                .and_then(|ty| ty.get_managed_type())
                .map(|gc_type| {
                    if gc_type == "Self" {
                        module_name
                    } else {
                        gc_type
                    }
                })
        } else {
            None
        }
    } else {
        None
    };

    if let Some(gc_type) = gc_type {
        writer(format!("{ident}{mapped_method} = function({args_str})"));

        #[cfg(feature = "assert_ffi_input")]
        nil_params.iter().for_each(|param_name| {
            writer(format!(
                "{ident}{IDENT}assert({param_name}, '{module_name}.{}: {param_name} == nil')",
                method.as_ffi_name(),
            ))
        });

        // remove non-copyable arguments sent by value from Lua GC
        for arg in value_args {
            writer(format!("{ident}{IDENT}ffi.gc({arg}, nil)"));
        }

        writer(format!(
            "{ident}{IDENT}local _instance = libphx.{module_name}_{}({args_str})",
            method.as_ffi_name(),
        ));
        writer(format!(
            "{ident}{IDENT}return Core.ManagedObject(_instance, libphx.{gc_type}_Free)"
        ));
        writer(format!("{ident}end,"));
        return;
    }

    if !value_args.is_empty() {
        writer(format!("{ident}{mapped_method} = function({args_str})"));

        #[cfg(feature = "assert_ffi_input")]
        nil_params.iter().for_each(|param_name| {
            writer(format!(
                "{ident}{IDENT}assert({param_name}, '{module_name}.{mapped_method}: {param_name} == nil')"
            ))
        });

        // remove non-copyable arguments sent by value from Lua GC
        for arg in value_args {
            writer(format!("{ident}{IDENT}ffi.gc({arg}, nil)"));
        }

        if method.ret.is_some() {
            writer(format!(
                "{ident}{IDENT}return libphx.{module_name}_{}({args_str})",
                method.as_ffi_name(),
            ));
        } else {
            writer(format!(
                "{ident}{IDENT}libphx.{module_name}_{}({args_str})",
                method.as_ffi_name(),
            ));
        }

        writer(format!("{ident}end,"));
        return;
    }

    #[cfg(feature = "assert_ffi_input")]
    if !nil_params.is_empty() {
        writer(format!("{ident}{mapped_method} = function({args_str})"));

        #[cfg(feature = "assert_ffi_input")]
        nil_params.iter().for_each(|param_name| {
            writer(format!(
                "{ident}{IDENT}assert({param_name}, '{module_name}.{mapped_method}: {param_name} == nil')"
            ))
        });

        if method.ret.is_some() && !method.bind_args.gen_out_param() {
            writer(format!(
                "{ident}{IDENT}return libphx.{module_name}_{}({args_str})",
                method.as_ffi_name(),
            ));
        } else {
            writer(format!(
                "{ident}{IDENT}libphx.{module_name}_{}({args_str})",
                method.as_ffi_name(),
            ));
        }

        writer(format!("{ident}end,"));
        return;
    }

    writer(format!(
        "{ident}{mapped_method} = libphx.{module_name}_{},",
        method.as_ffi_name(),
    ));
}
