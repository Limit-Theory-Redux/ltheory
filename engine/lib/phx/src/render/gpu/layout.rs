//! Shader binding layout (doc/engine/render-api-v2.md, sections 1.3 and 2).
//!
//! GLSL 330 has no `layout(binding=)`, so the shader preprocessor owns the
//! group/binding assignment. `#group N` marks the declarations that follow
//! (uniform blocks and samplers) as belonging to bind group N. The
//! preprocessor strips the directive, records the declarations in a
//! [`ShaderLayout`], and the executor rewrites them to `set`/`binding` form
//! (see `WGPU_FIRST_TEXTURE_BINDING`).
//!
//! Fixed limits, identical for every shader, whose groups together hold at most
//! [`MAX_UNITS`] samplers:
//!
//! | group | uniform blocks | samplers |
//! |---|---|---|
//! | 0 frame/view | 4 | 3 |
//! | 1 material | 4 | 5 |
//! | 2 draw | 4 | 2 |
//! | 3 pass inputs | 4 | 7 |

use std::collections::HashMap;

pub const GROUP_COUNT: usize = 4;
/// Number of samplers each group can declare.
pub const GROUP_UNIT_COUNT: [u32; GROUP_COUNT] = [3, 5, 2, 7];
/// Number of samplers a program can declare over all its groups: what wgpu's
/// default limits (`max_samplers_per_shader_stage`) and Metal allow a stage,
/// as every group is visible to both stages.
pub const MAX_UNITS: u32 = 16;
/// Number of uniform blocks each group can declare.
pub const BLOCKS_PER_GROUP: u32 = 4;

pub const GROUP_FRAME: u8 = 0;
pub const GROUP_MATERIAL: u8 = 1;
pub const GROUP_DRAW: u8 = 2;
pub const GROUP_INPUTS: u8 = 3;

/// wgpu numbering inside a bind group (`set` = group): the `k`-th uniform block
/// is binding `k`, the `i`-th sampler is a texture at
/// `WGPU_FIRST_TEXTURE_BINDING + 2 * i` and its sampler object right after it
/// (naga needs separate texture and sampler declarations; the
/// combined-sampler split of the wgpu shader adaptation pairs them again at
/// the use sites).
pub const WGPU_FIRST_TEXTURE_BINDING: u32 = BLOCKS_PER_GROUP;

/// wgpu binding of the `k`-th uniform block of a group.
pub const fn wgpu_block_binding(k: u8) -> u32 {
    k as u32
}

/// wgpu binding of the texture of the `i`-th sampler of a group.
pub const fn wgpu_texture_binding(i: u8) -> u32 {
    WGPU_FIRST_TEXTURE_BINDING + 2 * i as u32
}

/// wgpu binding of the sampler object of the `i`-th sampler of a group.
pub const fn wgpu_sampler_binding(i: u8) -> u32 {
    wgpu_texture_binding(i) + 1
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum TexDim {
    D1,
    D2,
    D3,
    Cube,
}

impl TexDim {
    pub fn from_sampler_type(ty: &str) -> Option<TexDim> {
        match ty {
            "sampler1D" => Some(TexDim::D1),
            "sampler2D" => Some(TexDim::D2),
            "sampler3D" => Some(TexDim::D3),
            "samplerCube" => Some(TexDim::Cube),
            _ => None,
        }
    }
}

/// One uniform block declared under a `#group`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BlockDecl {
    pub name: String,
    pub group: u8,
    /// Index within the group, in declaration order.
    pub index: u8,
}

/// One sampler declared under a `#group`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TextureDecl {
    pub name: String,
    pub group: u8,
    pub index: u8,
    pub dim: TexDim,
}

/// What the preprocessor recorded for one stage, before the vertex and
/// fragment stages are merged into one program layout.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct StageLayout {
    /// `(name, group)` in declaration order.
    pub blocks: Vec<(String, u8)>,
    /// `(name, group, dim)` in declaration order.
    pub textures: Vec<(String, u8, TexDim)>,
    /// Problems found while recording (bad `#group`, mismatched duplicates).
    pub errors: Vec<String>,
}

/// Program-wide layout: the merge of both stages' declarations, with
/// bindings assigned by first appearance (vertex first) within each group.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ShaderLayout {
    /// What the program is called where its GPU time is listed (`GpuCapture`); empty when it has no name.
    pub name: String,
    pub blocks: Vec<BlockDecl>,
    pub textures: Vec<TextureDecl>,
}

impl ShaderLayout {
    /// Merge stage layouts. Returns the layout plus any errors (a group
    /// holding more blocks/samplers than its binding range, a program more than
    /// `MAX_UNITS` samplers, or one name declared with two different groups or
    /// dimensions).
    pub fn merge(stages: &[&StageLayout]) -> (ShaderLayout, Vec<String>) {
        let mut layout = ShaderLayout::default();
        let mut errors = Vec::new();
        let mut block_counts = [0u32; GROUP_COUNT];
        let mut texture_counts = [0u32; GROUP_COUNT];

        for stage in stages {
            errors.extend(stage.errors.iter().cloned());
            for (name, group) in &stage.blocks {
                if let Some(existing) = layout.blocks.iter().find(|b| &b.name == name) {
                    if existing.group != *group {
                        errors.push(format!(
                            "uniform block '{name}' declared in group {} and group {group}",
                            existing.group
                        ));
                    }
                    continue;
                }
                let g = *group as usize;
                if block_counts[g] >= BLOCKS_PER_GROUP {
                    errors.push(format!(
                        "group {group} declares more than {BLOCKS_PER_GROUP} uniform blocks ('{name}')"
                    ));
                    continue;
                }
                layout.blocks.push(BlockDecl {
                    name: name.clone(),
                    group: *group,
                    index: block_counts[g] as u8,
                });
                block_counts[g] += 1;
            }
            for (name, group, dim) in &stage.textures {
                if let Some(existing) = layout.textures.iter().find(|t| &t.name == name) {
                    if existing.group != *group || existing.dim != *dim {
                        errors.push(format!(
                            "sampler '{name}' declared as {:?} in group {} and {dim:?} in group {group}",
                            existing.dim, existing.group
                        ));
                    }
                    continue;
                }
                let g = *group as usize;
                if texture_counts[g] >= GROUP_UNIT_COUNT[g] {
                    errors.push(format!(
                        "group {group} declares more than {} samplers ('{name}')",
                        GROUP_UNIT_COUNT[g]
                    ));
                    continue;
                }
                layout.textures.push(TextureDecl {
                    name: name.clone(),
                    group: *group,
                    index: texture_counts[g] as u8,
                    dim: *dim,
                });
                texture_counts[g] += 1;
            }
        }
        let units: u32 = texture_counts.iter().sum();
        if units > MAX_UNITS {
            errors.push(format!(
                "the groups declare {units} samplers together, more than {MAX_UNITS}"
            ));
        }
        (layout, errors)
    }

    pub fn block(&self, name: &str) -> Option<&BlockDecl> {
        self.blocks.iter().find(|b| b.name == name)
    }

    pub fn texture(&self, name: &str) -> Option<&TextureDecl> {
        self.textures.iter().find(|t| t.name == name)
    }

    pub fn is_empty(&self) -> bool {
        self.blocks.is_empty() && self.textures.is_empty()
    }
}

// ---------------------------------------------------------------------------
// Reflected block layouts (from naga's module).
// ---------------------------------------------------------------------------

/// GLSL type of a block member, as far as the engine's FFI types go.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum GlslType {
    Float,
    Int,
    UInt,
    Bool,
    Vec2,
    Vec3,
    Vec4,
    IVec2,
    IVec3,
    IVec4,
    UVec2,
    UVec3,
    UVec4,
    Mat3,
    Mat4,
    /// Anything else (matrices of other shapes, nested structs). Exposed to
    /// Lua as opaque padding bytes.
    Other,
}

impl GlslType {
    /// Size in bytes of one element when tightly packed (no std140 padding).
    pub fn packed_size(self) -> u32 {
        match self {
            GlslType::Float | GlslType::Int | GlslType::UInt | GlslType::Bool => 4,
            GlslType::Vec2 | GlslType::IVec2 | GlslType::UVec2 => 8,
            GlslType::Vec3 | GlslType::IVec3 | GlslType::UVec3 => 12,
            GlslType::Vec4 | GlslType::IVec4 | GlslType::UVec4 => 16,
            GlslType::Mat3 => 36,
            GlslType::Mat4 => 64,
            GlslType::Other => 0,
        }
    }

    /// FFI type used in the generated Lua struct, with its packed size.
    fn lua_type(self) -> Option<&'static str> {
        Some(match self {
            GlslType::Float => "float",
            GlslType::Int | GlslType::Bool => "int32_t",
            GlslType::UInt => "uint32_t",
            GlslType::Vec2 => "Vec2f",
            GlslType::Vec3 => "Vec3f",
            GlslType::Vec4 => "Vec4f",
            GlslType::IVec2 => "Vec2i",
            GlslType::IVec3 => "Vec3i",
            GlslType::IVec4 => "Vec4i",
            GlslType::UVec2 => "Vec2u",
            GlslType::UVec3 => "Vec3u",
            GlslType::UVec4 => "Vec4u",
            GlslType::Mat4 => "float[16]",
            GlslType::Mat3 | GlslType::Other => return None,
        })
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BlockMember {
    pub name: String,
    pub ty: GlslType,
    pub offset: u32,
    /// Array length; 1 for a non-array member.
    pub count: u32,
    pub array_stride: u32,
    pub matrix_stride: u32,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BlockLayout {
    pub name: String,
    /// Data size in bytes (the naga span rounded up to 16).
    pub size: u32,
    pub members: Vec<BlockMember>,
}

impl BlockLayout {
    /// The expected member of a fixed block, by name.
    pub fn member(&self, name: &str) -> Option<&BlockMember> {
        self.members.iter().find(|m| m.name == name)
    }

    /// Bytes of one member in the block's data: an array takes `count`
    /// strides, a `mat3` three std140 columns.
    pub fn member_bytes(m: &BlockMember) -> u32 {
        if m.count > 1 {
            m.count * m.array_stride.max(m.ty.packed_size())
        } else if m.ty == GlslType::Mat3 {
            48
        } else {
            m.ty.packed_size()
        }
    }

    /// A hash of everything the CPU side depends on: the block's name and
    /// size and every member's name, type, offset, array length and strides.
    /// It changes exactly when a ctype generated from the block would.
    /// (FNV-1a: stable between runs, which `DefaultHasher` does not promise.)
    pub fn layout_hash(&self) -> u32 {
        fn mix(h: &mut u32, bytes: &[u8]) {
            for &b in bytes {
                *h ^= b as u32;
                *h = h.wrapping_mul(16_777_619);
            }
        }
        let mut h = 2_166_136_261u32;
        mix(&mut h, self.name.as_bytes());
        mix(&mut h, &self.size.to_le_bytes());
        for m in &self.members {
            mix(&mut h, m.name.as_bytes());
            mix(&mut h, format!("{:?}", m.ty).as_bytes());
            for v in [m.offset, m.count, m.array_stride, m.matrix_stride] {
                mix(&mut h, &v.to_le_bytes());
            }
        }
        h
    }

    /// Copy every member of this (old) block that the `new` layout also has,
    /// by name, with the same type, array length and strides, from `old`
    /// bytes to `new_bytes`. Members the new block lacks are dropped, new
    /// ones are left as they are (zero).
    pub fn copy_members(&self, old: &[u8], new: &BlockLayout, new_bytes: &mut [u8]) -> CopyReport {
        let mut report = CopyReport::default();
        for m in &new.members {
            let Some(o) = self.member(&m.name) else {
                report.added.push(m.name.clone());
                continue;
            };
            let bytes = Self::member_bytes(m) as usize;
            let same = o.ty == m.ty
                && o.count == m.count
                && o.array_stride == m.array_stride
                && o.matrix_stride == m.matrix_stride;
            let (from, to) = (o.offset as usize, m.offset as usize);
            if same && bytes > 0 && from + bytes <= old.len() && to + bytes <= new_bytes.len() {
                new_bytes[to..to + bytes].copy_from_slice(&old[from..from + bytes]);
                report.copied.push(m.name.clone());
            } else {
                report.added.push(m.name.clone());
            }
        }
        for o in &self.members {
            if new.member(&o.name).is_none() {
                report.dropped.push(o.name.clone());
            }
        }
        report
    }

    /// A LuaJIT `ffi.typeof` declaration (an anonymous struct) with the exact
    /// byte layout of this block: members at their std140 offsets, explicit
    /// `_padN` fields for the holes, trailing pad up to the block size.
    /// Anonymous so it can be regenerated on hot reload without colliding
    /// with `ffi.cdef`. Arrays are exposed as raw 4-byte lanes
    /// (`float name[count * stride / 4]`, index by stride).
    pub fn lua_struct(&self) -> String {
        let mut members: Vec<&BlockMember> = self.members.iter().collect();
        members.sort_by_key(|m| m.offset);

        let mut out = String::from("struct { ");
        let mut cursor = 0u32;
        let mut pad = 0u32;
        let mut push_pad = |out: &mut String, bytes: u32| {
            if bytes > 0 {
                out.push_str(&format!("uint8_t _pad{pad}[{bytes}]; "));
                pad += 1;
            }
        };
        for m in members {
            if m.offset < cursor {
                // Overlapping members cannot be expressed; skip (should not
                // happen for std140 blocks).
                continue;
            }
            push_pad(&mut out, m.offset - cursor);
            cursor = m.offset;
            let name = sanitize(&m.name);
            if m.count > 1 {
                let bytes = m.count * m.array_stride.max(m.ty.packed_size());
                out.push_str(&format!("float {name}[{}]; ", bytes / 4));
                cursor += bytes;
                continue;
            }
            match (m.ty.lua_type(), m.ty) {
                (Some(ty), GlslType::Mat4) => {
                    out.push_str(&format!("{} {name}[16]; ", ty.trim_end_matches("[16]")));
                    cursor += 64;
                }
                (Some(ty), t) => {
                    out.push_str(&format!("{ty} {name}; "));
                    cursor += t.packed_size();
                }
                (None, GlslType::Mat3) => {
                    // std140: three vec4 columns.
                    out.push_str(&format!("float {name}[12]; "));
                    cursor += 48;
                }
                (None, _) => {
                    // Unknown type: reserve nothing; the tail pad covers it.
                }
            }
        }
        push_pad(&mut out, self.size.saturating_sub(cursor));
        out.push('}');
        out
    }
}

/// What `BlockLayout::copy_members` did, by member name. `added` holds the
/// members the new layout has that nothing was copied into (new, or changed
/// type), `dropped` the old members that have no counterpart.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct CopyReport {
    pub copied: Vec<String>,
    pub added: Vec<String>,
    pub dropped: Vec<String>,
}

fn sanitize(name: &str) -> String {
    name.chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || c == '_' {
                c
            } else {
                '_'
            }
        })
        .collect()
}

/// Reflected blocks for a linked shader, by name.
pub fn index_blocks(blocks: &[BlockLayout]) -> HashMap<&str, &BlockLayout> {
    blocks.iter().map(|b| (b.name.as_str(), b)).collect()
}

// ---------------------------------------------------------------------------
// naga reflection: used by the wgpu executor to build the `BlockLayout`s, and
// by the layout-parity test.
// ---------------------------------------------------------------------------

/// Build `BlockLayout`s for every uniform block in a naga module that has a
/// real (non-synthetic) name.
pub fn blocks_from_naga(module: &wgpu::naga::Module) -> Vec<BlockLayout> {
    use wgpu::naga::{AddressSpace, ScalarKind, TypeInner, VectorSize};

    let mut out = Vec::new();
    for (_, var) in module.global_variables.iter() {
        if var.space != AddressSpace::Uniform {
            continue;
        }
        let ty = &module.types[var.ty];
        let TypeInner::Struct { members, span } = &ty.inner else {
            continue;
        };
        // The wgpu path packs loose uniforms into a synthetic `_phx_plain_UBO`.
        let name = ty
            .name
            .clone()
            .or_else(|| var.name.clone())
            .unwrap_or_default();
        if name.starts_with("_phx") || name.is_empty() {
            continue;
        }
        let mut layout_members = Vec::new();
        for m in members {
            let mty = &module.types[m.ty];
            let (glsl, count, stride) = match &mty.inner {
                TypeInner::Scalar(s) => (scalar_type(s.kind), 1, 0),
                TypeInner::Vector { size, scalar } => {
                    let n = match size {
                        VectorSize::Bi => 2,
                        VectorSize::Tri => 3,
                        VectorSize::Quad => 4,
                    };
                    (vector_type(scalar.kind, n), 1, 0)
                }
                TypeInner::Matrix { columns, rows, .. } => {
                    let t = match (columns, rows) {
                        (VectorSize::Quad, VectorSize::Quad) => GlslType::Mat4,
                        (VectorSize::Tri, VectorSize::Tri) => GlslType::Mat3,
                        _ => GlslType::Other,
                    };
                    (t, 1, 0)
                }
                TypeInner::Array { base, size, stride } => {
                    let elem = match &module.types[*base].inner {
                        TypeInner::Scalar(s) => scalar_type(s.kind),
                        TypeInner::Vector { size, scalar } => {
                            let n = match size {
                                VectorSize::Bi => 2,
                                VectorSize::Tri => 3,
                                VectorSize::Quad => 4,
                            };
                            vector_type(scalar.kind, n)
                        }
                        TypeInner::Matrix {
                            columns: VectorSize::Quad,
                            rows: VectorSize::Quad,
                            ..
                        } => GlslType::Mat4,
                        _ => GlslType::Other,
                    };
                    let count = match size {
                        wgpu::naga::ArraySize::Constant(n) => n.get(),
                        _ => 1,
                    };
                    (elem, count, *stride)
                }
                _ => (GlslType::Other, 1, 0),
            };
            let _ = ScalarKind::Float;
            layout_members.push(BlockMember {
                name: m.name.clone().unwrap_or_default(),
                ty: glsl,
                offset: m.offset,
                count,
                array_stride: stride,
                matrix_stride: if glsl == GlslType::Mat4 { 16 } else { 0 },
            });
        }
        // std140 sizes round up to 16 bytes.
        let size = (*span).div_ceil(16) * 16;
        out.push(BlockLayout {
            name,
            size,
            members: layout_members,
        });
    }
    out
}

fn scalar_type(kind: wgpu::naga::ScalarKind) -> GlslType {
    use wgpu::naga::ScalarKind;
    match kind {
        ScalarKind::Float => GlslType::Float,
        ScalarKind::Sint => GlslType::Int,
        ScalarKind::Uint => GlslType::UInt,
        ScalarKind::Bool => GlslType::Bool,
        _ => GlslType::Other,
    }
}

fn vector_type(kind: wgpu::naga::ScalarKind, n: u32) -> GlslType {
    use wgpu::naga::ScalarKind;
    match (kind, n) {
        (ScalarKind::Float, 2) => GlslType::Vec2,
        (ScalarKind::Float, 3) => GlslType::Vec3,
        (ScalarKind::Float, 4) => GlslType::Vec4,
        (ScalarKind::Sint, 2) => GlslType::IVec2,
        (ScalarKind::Sint, 3) => GlslType::IVec3,
        (ScalarKind::Sint, 4) => GlslType::IVec4,
        (ScalarKind::Uint, 2) => GlslType::UVec2,
        (ScalarKind::Uint, 3) => GlslType::UVec3,
        (ScalarKind::Uint, 4) => GlslType::UVec4,
        _ => GlslType::Other,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn wgpu_bindings_do_not_overlap() {
        // Blocks take 0..BLOCKS_PER_GROUP, then texture/sampler pairs follow.
        assert_eq!(wgpu_block_binding(3), 3);
        assert_eq!(wgpu_texture_binding(0), BLOCKS_PER_GROUP);
        assert_eq!(wgpu_sampler_binding(0), BLOCKS_PER_GROUP + 1);
        assert_eq!(wgpu_texture_binding(1), BLOCKS_PER_GROUP + 2);
    }

    #[test]
    fn merge_reports_more_samplers_than_a_stage_holds() {
        let stage = |counts: [u32; GROUP_COUNT]| {
            let mut textures = Vec::new();
            for (g, n) in counts.iter().enumerate() {
                for k in 0..*n {
                    textures.push((format!("t{g}_{k}"), g as u8, TexDim::D2));
                }
            }
            StageLayout {
                textures,
                ..Default::default()
            }
        };
        let (_, errors) = ShaderLayout::merge(&[&stage([2, 5, 2, 7])]);
        assert!(errors.is_empty(), "{errors:?}");
        let (_, errors) = ShaderLayout::merge(&[&stage(GROUP_UNIT_COUNT)]);
        assert_eq!(errors.len(), 1, "{errors:?}");
        assert!(errors[0].contains("17 samplers together"), "{errors:?}");
    }

    #[test]
    fn merge_dedupes_and_numbers_in_declaration_order() {
        let vs = StageLayout {
            blocks: vec![("ViewBlock".into(), 0)],
            textures: vec![("envMap".into(), 0, TexDim::Cube)],
            errors: vec![],
        };
        let fs = StageLayout {
            blocks: vec![("ViewBlock".into(), 0), ("Params".into(), 2)],
            textures: vec![
                ("envMap".into(), 0, TexDim::Cube),
                ("irMap".into(), 0, TexDim::Cube),
                ("src".into(), 3, TexDim::D2),
            ],
            errors: vec![],
        };
        let (layout, errors) = ShaderLayout::merge(&[&vs, &fs]);
        assert!(errors.is_empty(), "{errors:?}");
        let block = |n| layout.block(n).map(|b| (b.group, b.index));
        let texture = |n| layout.texture(n).map(|t| (t.group, t.index));
        assert_eq!(block("ViewBlock"), Some((0, 0)));
        assert_eq!(block("Params"), Some((2, 0)));
        assert_eq!(texture("envMap"), Some((0, 0)));
        assert_eq!(texture("irMap"), Some((0, 1)));
        assert_eq!(texture("src"), Some((3, 0)));
    }

    #[test]
    fn merge_reports_overflow_and_conflicts() {
        let fs = StageLayout {
            blocks: vec![],
            textures: (0..4).map(|i| (format!("t{i}"), 2u8, TexDim::D2)).collect(),
            errors: vec![],
        };
        let (_, errors) = ShaderLayout::merge(&[&fs]);
        assert_eq!(errors.len(), 2, "{errors:?}"); // group 2 owns two units

        let a = StageLayout {
            blocks: vec![("B".into(), 1)],
            ..Default::default()
        };
        let b = StageLayout {
            blocks: vec![("B".into(), 2)],
            ..Default::default()
        };
        let (_, errors) = ShaderLayout::merge(&[&a, &b]);
        assert_eq!(errors.len(), 1);
    }

    fn member(name: &str, ty: GlslType, offset: u32) -> BlockMember {
        BlockMember {
            name: name.into(),
            ty,
            offset,
            count: 1,
            array_stride: 0,
            matrix_stride: 0,
        }
    }

    fn params(members: Vec<BlockMember>, size: u32) -> BlockLayout {
        BlockLayout {
            name: "MaterialParams".into(),
            size,
            members,
        }
    }

    #[test]
    fn layout_hash_changes_with_the_layout_only() {
        let a = params(
            vec![
                member("color", GlslType::Vec3, 0),
                member("k", GlslType::Float, 12),
            ],
            16,
        );
        let same = a.clone();
        assert_eq!(a.layout_hash(), same.layout_hash());

        let mut moved = a.clone();
        moved.members[1].offset = 16;
        moved.size = 32;
        assert_ne!(a.layout_hash(), moved.layout_hash());

        let mut renamed = a.clone();
        renamed.members[1].name = "j".into();
        assert_ne!(a.layout_hash(), renamed.layout_hash());

        let mut retyped = a.clone();
        retyped.members[1].ty = GlslType::Int;
        assert_ne!(a.layout_hash(), retyped.layout_hash());
    }

    #[test]
    fn copy_members_goes_by_name() {
        let old = params(
            vec![
                member("color", GlslType::Vec3, 0),
                member("k", GlslType::Float, 12),
                member("gone", GlslType::Vec4, 16),
            ],
            32,
        );
        // New layout: `k` moved, `color` kept, `extra` added, `gone` removed.
        let new = params(
            vec![
                member("extra", GlslType::Vec4, 0),
                member("k", GlslType::Float, 16),
                member("color", GlslType::Vec3, 32),
            ],
            48,
        );
        let mut old_bytes = vec![0u8; 32];
        for (i, b) in old_bytes.iter_mut().enumerate() {
            *b = i as u8 + 1;
        }
        let mut new_bytes = vec![0u8; 48];
        let report = old.copy_members(&old_bytes, &new, &mut new_bytes);

        assert_eq!(report.copied, vec!["k".to_string(), "color".to_string()]);
        assert_eq!(report.added, vec!["extra".to_string()]);
        assert_eq!(report.dropped, vec!["gone".to_string()]);
        assert_eq!(
            &new_bytes[16..20],
            &old_bytes[12..16],
            "k moved from 12 to 16"
        );
        assert_eq!(
            &new_bytes[32..44],
            &old_bytes[0..12],
            "color moved from 0 to 32"
        );
        assert_eq!(&new_bytes[0..16], &[0u8; 16], "extra stays zero");
    }

    #[test]
    fn copy_members_skips_a_changed_type() {
        let old = params(vec![member("k", GlslType::Float, 0)], 16);
        let new = params(vec![member("k", GlslType::Vec4, 0)], 16);
        let mut new_bytes = vec![0u8; 16];
        let report = old.copy_members(&[9u8; 16], &new, &mut new_bytes);
        assert!(report.copied.is_empty());
        assert_eq!(report.added, vec!["k".to_string()]);
        assert_eq!(new_bytes, vec![0u8; 16]);
    }

    #[test]
    fn member_bytes_covers_arrays_and_matrices() {
        let mut m = member("a", GlslType::Vec4, 0);
        m.count = 7;
        m.array_stride = 16;
        assert_eq!(BlockLayout::member_bytes(&m), 112);
        assert_eq!(
            BlockLayout::member_bytes(&member("m", GlslType::Mat3, 0)),
            48
        );
        assert_eq!(
            BlockLayout::member_bytes(&member("m", GlslType::Mat4, 0)),
            64
        );
    }

    #[test]
    fn lua_struct_pads_std140_holes() {
        let block = BlockLayout {
            name: "Params".into(),
            size: 48,
            members: vec![
                BlockMember {
                    name: "color".into(),
                    ty: GlslType::Vec3,
                    offset: 0,
                    count: 1,
                    array_stride: 0,
                    matrix_stride: 0,
                },
                BlockMember {
                    name: "amount".into(),
                    ty: GlslType::Float,
                    offset: 12,
                    count: 1,
                    array_stride: 0,
                    matrix_stride: 0,
                },
                BlockMember {
                    name: "dir".into(),
                    ty: GlslType::Vec2,
                    offset: 16,
                    count: 1,
                    array_stride: 0,
                    matrix_stride: 0,
                },
            ],
        };
        assert_eq!(
            block.lua_struct(),
            "struct { Vec3f color; float amount; Vec2f dir; uint8_t _pad0[24]; }"
        );
    }
}
