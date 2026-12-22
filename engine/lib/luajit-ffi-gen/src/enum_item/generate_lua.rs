use super::EnumInfo;
use super::variants_info::VariantValue;
use crate::IDENT;
use crate::args::EnumAttrArgs;
use crate::ffi_generator::FFIGenerator;
use crate::impl_item::TypeVariant;

impl EnumInfo {
    /// Generate Lua FFI file
    pub fn gen_lua_ffi(&self, attr_args: &EnumAttrArgs, repr_type: &str) {
        let module_name = attr_args.name().unwrap_or(self.name.as_str());
        let enum_repr_ty = TypeVariant::from_rust_ffi_str(repr_type).unwrap_or(TypeVariant::U32);
        let variants_info = self.variants.get_info(attr_args.start_index());

        let mut ffi_gen = FFIGenerator::new(module_name);

        ffi_gen.set_type_decl_struct(enum_repr_ty.as_ffi(module_name).1);

        gen_class_definitions(
            &mut ffi_gen,
            &self.doc,
            module_name,
            &variants_info,
            attr_args.with_impl(),
        );
        gen_c_definitions(&mut ffi_gen, module_name, &variants_info);
        gen_global_symbol_table(&mut ffi_gen, module_name, &variants_info);

        if attr_args.with_impl() {
            ffi_gen.save();

            return;
        }

        ffi_gen.generate(attr_args.gen_dir(), attr_args.meta_dir());
    }
}

fn gen_class_definitions(
    ffi_gen: &mut FFIGenerator,
    doc: &[String],
    module_name: &str,
    variants_info: &[(&[String], &str, VariantValue)],
    with_impl: bool,
) {
    ffi_gen.add_class_definition("-- AUTO GENERATED. DO NOT MODIFY!".to_string());
    ffi_gen.add_class_definition("---@meta\n".to_string());

    doc.iter()
        .for_each(|d| ffi_gen.add_class_definition(format!("-- {d}")));
    if with_impl {
        ffi_gen.add_class_definition(format!("---@class (exact) {module_name}: integer"));
        for (_, name, _) in variants_info {
            ffi_gen.add_class_definition(format!("---@field {name} {module_name}"));
        }
    } else {
        ffi_gen.add_class_definition(format!("---@enum {module_name}"));
    }

    ffi_gen.add_class_definition(format!("{module_name} = {{"));

    let mut max_discriminant = variants_info
        .iter()
        .filter_map(|v| match v.2 {
            VariantValue::Literal(l) => Some(l + 1),
            VariantValue::Expr(_) => None,
        })
        .max()
        .unwrap_or_default();
    variants_info.iter().for_each(|(docs, name, value)| {
        docs.iter()
            .for_each(|doc| ffi_gen.add_class_definition(format!("{IDENT}-- {doc}")));

        match value {
            VariantValue::Literal(l) => {
                ffi_gen.add_class_definition(format!("{IDENT}{name} = {l},"));
            }
            VariantValue::Expr(e) => {
                ffi_gen.add_class_definition(format!(
                    "{IDENT}{name} = {}, -- {}",
                    max_discriminant,
                    e.to_string().replace(" ", "")
                ));
                max_discriminant += 1;
            }
        }
    });

    ffi_gen.add_class_definition("}\n");
}

fn gen_c_definitions(
    ffi_gen: &mut FFIGenerator,
    module_name: &str,
    variants_info: &[(&[String], &str, VariantValue)],
) {
    let max_ret_len = std::cmp::max("cstr".len(), module_name.len());

    if variants_info.iter().any(|v| v.2.is_expr()) {
        variants_info.iter().for_each(|(_, name, _)| {
            ffi_gen.add_c_definition(format!(
                "{IDENT}{IDENT}{IDENT}{module_name:<max_ret_len$} {module_name}_{name};"
            ));
        });
        ffi_gen.add_c_definition("");
    }

    ffi_gen.add_c_definition(format!(
        "{IDENT}{IDENT}{IDENT}{0:<1$} {module_name}_ToString({module_name});",
        "cstr", max_ret_len
    ));
}

fn gen_global_symbol_table(
    ffi_gen: &mut FFIGenerator,
    module_name: &str,
    variants_info: &[(&[String], &str, VariantValue)],
) {
    let max_variant_len = variants_info
        .iter()
        .map(|(_, name, _)| name.len())
        .max()
        .unwrap_or(0);
    let max_variant_len = std::cmp::max(max_variant_len, "ToString".len());

    variants_info
        .iter()
        .for_each(|(_, name, value)| match value {
            VariantValue::Literal(l) => ffi_gen.add_global_symbol(format!(
                "{IDENT}{IDENT}{IDENT}{name:<max_variant_len$} = {l},",
            )),
            VariantValue::Expr(_) => ffi_gen.add_global_symbol(format!(
                "{IDENT}{IDENT}{IDENT}{name:<max_variant_len$} = libphx.{module_name}_{name},",
            )),
        });

    ffi_gen.add_global_symbol("");

    ffi_gen.add_global_symbol(format!(
        "{IDENT}{IDENT}{IDENT}{0:<1$} = libphx.{module_name}_ToString,",
        "ToString", max_variant_len
    ));
}
