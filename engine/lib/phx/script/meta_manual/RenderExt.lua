-- Manual LuaLS type definitions for Render API v2 ffi_ext wrappers.
-- These ffi_ext files inject the global `Renderer` singleton so Lua call sites
-- don't pass it explicitly. Kept in meta_manual/ so luajit_ffi_gen never overwrites them.

---@meta

---@class (exact) TexDesc
---@field mips? boolean|integer
---@field usage? integer

---@class (exact) TexViewOpts
---@field baseMip? integer
---@field mipCount? integer

--------------------------------------------------------------------------------
-- RenderPass (ffi_ext/RenderPass.lua)

---@alias ShaderUniformValue number|integer|boolean|Vec2f|Vec3f|Vec4f|Vec2i|Vec3i|Vec4i|Vec2u|Vec3u|Vec4u|Matrix|Color|ffi.cdata*

---@class ShaderParams: ffi.cdata*
---@field [string] ShaderUniformValue

---@class (exact) RenderPass
---@field public finish fun(self: RenderPass)
---@field public setPipeline fun(self: RenderPass, pipeline: Pipeline|integer)
---@field public setInputs fun(self: RenderPass, ...: TexView|Sampler|integer)
---@field public setInput fun(self: RenderPass, slot: integer, view: TexView, sampler: Sampler|integer)
---@field public clearInput fun(self: RenderPass, slot: integer)
---@field public setBindGroup fun(self: RenderPass, group: integer, bindGroup: BindGroup)
---@field public drawMesh fun(self: RenderPass, mesh: Mesh)
---@field public drawMeshInstanced fun(self: RenderPass, mesh: Mesh, instances: ffi.cdata*, count: integer)
---@field public drawInstancedIndices fun(self: RenderPass, mesh: Mesh, indices: ffi.cdata*, count: integer)
---@field public drawFullscreen fun(self: RenderPass)
---@field public setViewport fun(self: RenderPass, x: number, y: number, width: number, height: number)
---@field public setScissor fun(self: RenderPass, x: number, y: number, width: number, height: number)
---@field public clearScissor fun(self: RenderPass)
---@field public setUiTransform fun(self: RenderPass, transform: Matrix)

--- `pass:alloc(T)`: a zeroed `T*` for this draw's uniforms.
---@generic T
---@param T ShaderBlockType<T>
---@return T
function RenderPass:alloc(T) end

--------------------------------------------------------------------------------
-- Shader (ffi_ext/Shader.lua)

---@class (exact) ShaderBlockType<T>: ffi.ctype*
---@overload fun(): T

---@class (exact) Shader: ffi.cdata*
---@field public Create fun(vs: string, fs: string): Shader
---@field public Load fun(vsName: string, fsName: string): Shader
---@field public reload fun(self: Shader): boolean
---@field public free fun(self: Shader)

---@overload fun(self: Shader, name: "DrawBlock"): ShaderBlockType<DrawBlockData>
---@param name string
---@return ShaderBlockType<ShaderParams>
function Shader:blockType(name) end

--------------------------------------------------------------------------------
-- Pipeline & Sampler (ffi_ext/Pipeline.lua, ffi_ext/Sampler.lua)

---@class (exact) Pipeline
---@field public Get fun(desc: PipelineDesc): integer

---@class (exact) Sampler
---@field public Get fun(desc: SamplerDesc): integer

--------------------------------------------------------------------------------
-- Tex1D / Tex2D / Tex3D / TexCube (ffi_ext/Tex*.lua)

---@class (exact) Tex1D: ffi.cdata*
---@field public Create fun(size: integer, format: TexFormat, desc?: TexDesc): Tex1D
---@field public view fun(self: Tex1D, opts?: TexViewOpts): TexView
---@field public genMipmap fun(self: Tex1D)
---@field public getDataBytes fun(self: Tex1D, pf: PixelFormat, df: DataFormat): Bytes
---@field public setDataBytes fun(self: Tex1D, data: Bytes|ffi.cdata*, pf: PixelFormat, df: DataFormat)
---@field public setTexel fun(self: Tex1D, x: integer, r: number, g: number, b: number, a: number)

---@class (exact) Tex2D: ffi.cdata*
---@field public Create fun(sx: integer, sy: integer, format: TexFormat, desc?: TexDesc): Tex2D
---@field public Load fun(name: string): Tex2D
---@field public LoadSrgb fun(name: string): Tex2D
---@field public ScreenCapture fun(): Tex2D
---@field public view fun(self: Tex2D, opts?: TexViewOpts): TexView
---@field public save fun(self: Tex2D, path: string)
---@field public clear fun(self: Tex2D, r: number, g: number, b: number, a: number)
---@field public deepClone fun(self: Tex2D): Tex2D
---@field public genMipmap fun(self: Tex2D)
---@field public getDataBytes fun(self: Tex2D, pf: PixelFormat, df: DataFormat): Bytes
---@field public setDataBytes fun(self: Tex2D, data: Bytes|ffi.cdata*, pf: PixelFormat, df: DataFormat)
---@field public setTexel fun(self: Tex2D, x: integer, y: integer, r: number, g: number, b: number, a: number)
---@field public free fun(self: Tex2D)

---@class (exact) Tex3D: ffi.cdata*
---@field public Create fun(sx: integer, sy: integer, sz: integer, format: TexFormat, desc?: TexDesc): Tex3D
---@field public view fun(self: Tex3D, opts?: TexViewOpts): TexView
---@field public genMipmap fun(self: Tex3D)
---@field public getDataBytes fun(self: Tex3D, pf: PixelFormat, df: DataFormat): Bytes
---@field public setDataBytes fun(self: Tex3D, data: Bytes|ffi.cdata*, pf: PixelFormat, df: DataFormat)

---@class (exact) TexCube: ffi.cdata*
---@field public Create fun(size: integer, format: TexFormat, desc?: TexDesc): TexCube
---@field public Load fun(path: string): TexCube
---@field public view fun(self: TexCube, opts?: TexViewOpts): TexView
---@field public clear fun(self: TexCube, r: number, g: number, b: number, a: number)
---@field public save fun(self: TexCube, path: string)
---@field public saveLevel fun(self: TexCube, path: string, level: integer)
---@field public getDataBytes fun(self: TexCube, face: CubeFace, level: integer, pf: PixelFormat|TexFormat, df: DataFormat): Bytes
---@field public genMipmap fun(self: TexCube)
---@field public setDataBytes fun(self: TexCube, data: Bytes|ffi.cdata*, face: CubeFace, level: integer, pf: PixelFormat|TexFormat, df: DataFormat)
---@field public genIRMap fun(self: TexCube, sampleCount: integer): TexCube

--------------------------------------------------------------------------------
-- Mesh & Font (ffi_ext/Mesh.lua, ffi_ext/Font.lua)

---@class (exact) Mesh
---@field public getBound fun(self: Mesh): Box3f
---@field public getCenter fun(self: Mesh): Vec3f
---@field public computeAO fun(self: Mesh, radius: number)
---@field public aoJob fun(self: Mesh, radius: number): MeshBakeJob
---@field public computeOcclusion fun(self: Mesh, tex: Tex3D, radius: number)
---@field public occlusionJob fun(self: Mesh, tex: Tex3D, radius: number): MeshBakeJob
---@field public resourceId fun(self: Mesh): integer
---@field public drawNormals fun(self: Mesh, scale: number)
---@field public lockVertexData fun(self: Mesh, fn: (fun(vertices: ffi.cdata*, vertexCount: integer))|ffi.cdata*)
---@field public lockIndexData fun(self: Mesh, fn: (fun(indices: ffi.cdata*, indexCount: integer))|ffi.cdata*)

---@class (exact) MeshBakeJob: ffi.cdata*
---@field public step fun(self: MeshBakeJob, budget?: number): boolean
---@field public finish fun(self: MeshBakeJob)

---@class (exact) Font: ffi.cdata*
---@field public Load fun(name: string, size: integer): Font
---@field public getSize fun(self: Font, text: string): Vec4i
---@field public getSize2 fun(self: Font, text: string): Vec2i
---@field public draw fun(self: Font, text: string, x: number, y: number, color: Color)
---@field public drawOutlined fun(self: Font, text: string, x: number, y: number, color: Color, outlineColor: Color, halo?: Color)

--------------------------------------------------------------------------------
-- Imm (ffi_ext/Imm.lua)

---@class (exact) Imm
---@field public Rect fun(x: number, y: number, w: number, h: number, color: Color)
---@field public Border fun(s: number, x: number, y: number, w: number, h: number, color: Color)
---@field public Image fun(tex: Tex2D|TexView, sampler: Sampler|integer, x: number, y: number, w: number, h: number, u0: number, v0: number, u1: number, v1: number, color: Color)
---@field public Icon fun(tex: Tex2D|TexView, sampler: Sampler|integer, x: number, y: number, w: number, h: number, color: Color)
---@field public Shape fun(shape: Shape|integer, x: number, y: number, w: number, h: number, color: Color, a?: number, b?: number, c?: number, d?: number)
---@field public Tri fun(x1: number, y1: number, x2: number, y2: number, x3: number, y3: number, color: Color)
---@field public TriGlow fun(x1: number, y1: number, x2: number, y2: number, x3: number, y3: number, color: Color, pad: number)
---@field public Line fun(x1: number, y1: number, x2: number, y2: number, color: Color, width: number)
---@field public LineGlow fun(x1: number, y1: number, x2: number, y2: number, color: Color, fade: boolean, pad: number)
---@field public Point fun(x: number, y: number, size: number, color: Color)
---@field public Box3 fun(b: Box3f|Box3d)
---@field public Line3 fun(p1: Vec3f|Position, p2: Vec3f|Position, color: Color, width: number, depth?: boolean)
---@field public Point3 fun(p: Vec3f|Position, color: Color, size: number, depth?: boolean)

--------------------------------------------------------------------------------
-- ClipRect (ffi_ext/ClipRect.lua)

---@class (exact) ClipRect
---@field public Push fun(x: number, y: number, sx: number, sy: number)
---@field public PushCombined fun(x: number, y: number, sx: number, sy: number)
---@field public PushDisabled fun()
---@field public PushTransform fun(tx: number, ty: number, sx: number, sy: number)
---@field public Pop fun()
---@field public PopTransform fun()

--------------------------------------------------------------------------------
-- HmGui (ffi_ext/HmGui.lua)

---@class (exact) HmGui
---@field public endGui fun(self: HmGui)
---@field public draw fun(self: HmGui)
---@field public beginWindow fun(self: HmGui, name?: string)
---@field public endWindow fun(self: HmGui)
---@field public spacer fun(self: HmGui)
---@field public horizontalDivider fun(self: HmGui, height: number)
---@field public verticalDivider fun(self: HmGui, width: number)

--------------------------------------------------------------------------------
-- Material (ffi_ext/Material.lua — Rust GPU Material)

---@class (exact) Material: ffi.cdata*
---@field public Create fun(shader: Shader, blend: BlendMode, cull: CullFace, depthTest: boolean, depthWrite: boolean): Material
---@field public commit fun(self: Material)
---@field public refreshShader fun(self: Material): ffi.cdata*
---@field public paramsPointer fun(self: Material): ffi.cdata*

--------------------------------------------------------------------------------
-- SDF (ffi_ext/SDF.lua)

---@class (exact) SDF: ffi.cdata*
---@field public FromTex3D fun(tex: Tex3D): SDF

--------------------------------------------------------------------------------
-- ShaderError (ffi_ext/ShaderError.lua)

---@class (exact) ShaderError
---@field public GetCount fun(): integer
---@field public HasNewErrors fun(): boolean
---@field public AcknowledgeErrors fun()
---@field public GetShaderKey fun(index: integer): ffi.cdata*
---@field public GetErrorType fun(index: integer): ffi.cdata*
---@field public GetMessage fun(index: integer): ffi.cdata*
---@field public GetTimestamp fun(index: integer): number
---@field public Clear fun()
---@field public ClearAt fun(index: integer)
---@field public ClearForShader fun(shaderKey: string)
---@field public Update fun()
---@field public GetLatestMessage fun(): ffi.cdata*
---@field public GetLatestShaderKey fun(): ffi.cdata*

--------------------------------------------------------------------------------
-- ShaderWatcher (ffi_ext/ShaderWatcher.lua)

---@class (exact) ShaderWatcher
---@field public Init fun(): boolean
---@field public Shutdown fun()
---@field public IsActive fun(): boolean
---@field public Register fun(shaderKey: string, vsPath: string, fsPath: string)
---@field public Poll fun(): integer
---@field public GetChanged fun(index: integer): ffi.cdata*
---@field public ClearChanged fun()

--------------------------------------------------------------------------------
-- TexGen (ffi_ext/TexGen.lua)

---@class (exact) TexGenOpts
---@field shader Shader
---@field size? integer
---@field format? TexFormat
---@field params? ffi.cdata*
---@field inputs? { [1]: TexView, [2]: integer }[]
---@field label? string
---@field mips? boolean

---@class (exact) TexGen
---@field public Cube fun(opts: TexGenOpts): TexCube
---@field public CubeInto fun(cube: TexCube, opts: TexGenOpts)
---@field public Volume fun(opts: TexGenOpts): Tex3D
---@field public pause (fun())|nil called between the slices of a cube being made (a loading screen hands the frame back there)
---@field public sliceBudget number seconds of GPU work between two `pause` calls

--------------------------------------------------------------------------------
-- Window (ffi_ext/Window.lua)

---@class (exact) Window
---@field public beginDraw fun(self: Window)
---@field public endDraw fun(self: Window)

--------------------------------------------------------------------------------
-- Physics (ffi_ext/Physics.lua)

---@class (exact) Physics
---@field public rayCast fun(self: Physics, ray: Ray): RayCastResult
---@field public sphereCast fun(self: Physics, sphere: Sphere): ShapeCastResult
---@field public boxCast fun(self: Physics, pos: Position, rot: Quat, halfExtents: Vec3f): ShapeCastResult
---@field public drawWireframes fun(self: Physics, eye: Position)
---@field public drawWireframesInRange fun(self: Physics, eye: Position, maxRange: number)

--------------------------------------------------------------------------------
-- SoundInstance (ffi_ext/SoundInstance.lua)

---@class (exact) SoundInstance: ffi.cdata*
---@field public setVolume fun(self: SoundInstance, volume: number, fadeMS?: integer)
---@field public stop fun(self: SoundInstance, fadeMS?: integer)

--------------------------------------------------------------------------------
-- Audio (ffi_ext/Audio.lua)

---@class (exact) Audio
---@field public play fun(self: Audio, sound: Sound, initialVolume?: number, fadeMS?: integer): SoundInstance
---@field public play3d fun(self: Audio, sound: Sound, initialVolume?: number, fadeMS?: integer, initPos?: Position, minDistance?: number, maxDistance?: number): SoundInstance

--------------------------------------------------------------------------------
-- SceneList (ffi_ext/SceneList.lua)

---@class (exact) SceneTransform: ffi.cdata*
---@field public world Matrix
---@field public cx number
---@field public cy number
---@field public cz number
---@field public scale number
---@field public index integer
---@field public fade number

---@class (exact) SceneList: ffi.cdata*
---@field public reset fun(self: SceneList)
---@field public addTransform fun(self: SceneList): SceneTransform
---@field public addBody fun(self: SceneList, rb: RigidBody, scale: number, eye: Position, bound: number, id: EntityId|integer): SceneTransform|nil
---@field public addItem fun(self: SceneList, transform: integer, mesh: Mesh, material: MaterialInstance, entity?: Entity): integer
---@field public submit fun(self: SceneList, pass: RenderPass, blend: BlendMode, cull?: boolean)

--------------------------------------------------------------------------------
-- FFI struct fields & legacy/ext methods not in generated meta

---@class (exact) Matrix: ffi.cdata*
---@field public m number[]

---@class (exact) ReadbackTicket
---@field public free fun(self: ReadbackTicket)

---@class (exact) TimeStamp
---@field public getElapsed fun(self: TimeStamp): number

---@class (exact) Sound
---@field public set3DPos fun(self: Sound, pos: Vec3f, vel?: Vec3f)

---@class (exact) Time
---@field public second integer
---@field public minute integer
---@field public hour integer
---@field public dayOfWeek integer
---@field public dayOfMonth integer
---@field public dayOfYear integer
---@field public month integer
---@field public year integer

---@class (exact) string
---@field public beginsWith fun(self: string, prefix: string): boolean
---@field public split fun(self: string, sep?: string): string[]

---@class (exact) RayCastResult
---@field public body RigidBody|nil
---@field public normx number
---@field public normy number
---@field public normz number
---@field public posx number
---@field public posy number
---@field public posz number
---@field public t number

---@class (exact) HmGui
---@field public button fun(self: HmGui, label: string): boolean
---@field public checkbox fun(self: HmGui, label: string, value: boolean): boolean

---@class (exact) Renderer
---@field public updateCameraUbo fun(self: Renderer, mView: Matrix, mProj: Matrix, ex: number, ey: number, ez: number, sx: number, sy: number, sz: number)
