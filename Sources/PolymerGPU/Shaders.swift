// GPU shader contracts (Metal Shading Language and Direct3D 12 HLSL),
// uniform/instance layout verification, and a pure-Swift SoftwareGPURasterizer
// that executes CompiledFrame batches directly into a PolymerRender.Bitmap
// for deterministic headless pixel-parity checks.
import PolymerBase
import PolymerText
import PolymerRender

/// Per-frame shader uniform block shared by Metal (`buffer(1)`) and D3D12 (`cbuffer b0`).
/// 16 bytes (4 floats), matching 16-byte GPU constant buffer alignment rules.
public struct GPUShaderUniforms: Equatable, Hashable, Sendable {
    public var viewportWidth: Float
    public var viewportHeight: Float
    public var scale: Float
    public var time: Float

    public init(viewportWidth: Float, viewportHeight: Float, scale: Float = 1.0, time: Float = 0.0) {
        self.viewportWidth = viewportWidth
        self.viewportHeight = viewportHeight
        self.scale = scale
        self.time = time
    }
}

/// Per-pass constants of the backdrop blur shaders (`blurBoxFragment`, `blurResolveFragment`):
/// Metal fragment `buffer(0)`, D3D12 `cbuffer b1` (12 root constants). 48 bytes.
public struct GPUBlurParams: Equatable, Hashable, Sendable {
    /// The blur box in target pixels.
    public var boxX: Int32
    public var boxY: Int32
    public var boxW: Int32
    public var boxH: Int32
    /// Box radius of this pass (`blurBoxFragment`).
    public var radius: Int32
    /// 1 for the horizontal pass, 0 for the vertical one.
    public var horizontal: Int32
    /// Clip-mask texel = target pixel + offset (`blurResolveFragment`).
    public var maskOffsetX: Int32
    public var maskOffsetY: Int32
    /// 1 when `blurResolveFragment` mixes by the clip mask.
    public var hasMask: Int32
    public var pad0: Int32 = 0
    public var pad1: Int32 = 0
    public var pad2: Int32 = 0

    public init(box: PixelRect, radius: Int = 0, horizontal: Bool = false,
                maskOffsetX: Int = 0, maskOffsetY: Int = 0, hasMask: Bool = false) {
        boxX = Int32(box.x); boxY = Int32(box.y); boxW = Int32(box.width); boxH = Int32(box.height)
        self.radius = Int32(radius)
        self.horizontal = horizontal ? 1 : 0
        self.maskOffsetX = Int32(maskOffsetX)
        self.maskOffsetY = Int32(maskOffsetY)
        self.hasMask = hasMask ? 1 : 0
    }
}

/// Authoritative MSL and HLSL shader sources matching `GPUQuadInstance`, `GPUShaderUniforms`
/// and `GPUBlurParams`. Both define the same entry points under the same names, so a
/// `GPUPipelineDescriptor` means the same thing on every backend:
/// `quadVertex` with `solidRectFragment`, `glyphFragment`, `imageFragment`,
/// `pathCoverageFragment` (texture 0 = the batch texture, texture 1 = clip mask), and
/// `blurVertex` with `blurBoxFragment` / `blurResolveFragment` for backdrop blur.
public enum GPUShaderSources {
    /// Entry points every backend's shader source defines.
    public static let entryPoints = [
        "quadVertex", "solidRectFragment", "glyphFragment", "imageFragment", "pathCoverageFragment",
        "blurVertex", "blurBoxFragment", "blurResolveFragment",
    ]

    /// Complete Metal Shading Language vertex and fragment shaders for Polymer's instanced quad pipeline.
    public static let metalMSL: String = """
    #include <metal_stdlib>
    using namespace metal;

    struct GPUShaderUniforms {
        float viewportWidth;
        float viewportHeight;
        float scale;
        float time;
    };

    struct GPUQuadInstance {
        uint kind;
        float x;
        float y;
        float width;
        float height;
        float u0;
        float v0;
        float u1;
        float v1;
        float r;
        float g;
        float b;
        float a;
        float clipX;
        float clipY;
        float clipW;
        float clipH;
        float cornerRadius;
        float blurRadius;
        uint flags;
        float maskOffsetX;
        float maskOffsetY;
    };

    struct GPUBlurParams {
        int boxX;
        int boxY;
        int boxW;
        int boxH;
        int radius;
        int horizontal;
        int maskOffsetX;
        int maskOffsetY;
        int hasMask;
        int pad0;
        int pad1;
        int pad2;
    };

    struct QuadVertexOut {
        float4 position [[position]];
        float2 pixelPos;
        float2 uv;
        float4 color;
        float4 clipRect;
        float4 quadBounds;
        float2 maskOffset;
        float cornerRadius;
        uint kind [[flat]];
        uint flags [[flat]];
    };

    constant float2 kQuadCorners[6] = {
        float2(0.0, 0.0),
        float2(1.0, 0.0),
        float2(0.0, 1.0),
        float2(1.0, 0.0),
        float2(1.0, 1.0),
        float2(0.0, 1.0)
    };

    static inline bool polymerOutsideClip(float2 p, float4 clipRect) {
        return p.x < clipRect.x || p.y < clipRect.y ||
               p.x >= (clipRect.x + clipRect.z) || p.y >= (clipRect.y + clipRect.w);
    }

    static inline float polymerRoundedRectCoverage(float2 p, float4 rect, float radius) {
        if (radius <= 0.0) { return 1.0; }
        float2 halfSize = rect.zw * 0.5;
        float r = min(radius, min(halfSize.x, halfSize.y));
        float2 center = rect.xy + halfSize;
        float2 q = abs(p - center) - (halfSize - float2(r));
        float dist = length(max(q, float2(0.0))) + min(max(q.x, q.y), 0.0) - r;
        return clamp(0.5 - dist, 0.0, 1.0);
    }

    // Clip-path coverage of this pixel (1 when the instance has no clip mask).
    static inline float polymerClipMask(QuadVertexOut in, texture2d<float> clipMask) {
        if ((in.flags & 1u) == 0u) { return 1.0; }
        float2 t = floor(in.position.xy + in.maskOffset);
        return clipMask.read(uint2(t)).r;
    }

    vertex QuadVertexOut quadVertex(
        uint vertexID [[vertex_id]],
        uint instanceID [[instance_id]],
        device const GPUQuadInstance* instances [[buffer(0)]],
        constant GPUShaderUniforms& uniforms [[buffer(1)]]
    ) {
        GPUQuadInstance inst = instances[instanceID];
        float2 corner = kQuadCorners[vertexID % 6];
        float2 px = float2(inst.x, inst.y) + corner * float2(inst.width, inst.height);

        float ndcX = (px.x / max(uniforms.viewportWidth, 1.0)) * 2.0 - 1.0;
        float ndcY = 1.0 - (px.y / max(uniforms.viewportHeight, 1.0)) * 2.0;

        QuadVertexOut out;
        out.position = float4(ndcX, ndcY, 0.0, 1.0);
        out.pixelPos = px;
        out.uv = mix(float2(inst.u0, inst.v0), float2(inst.u1, inst.v1), corner);
        out.color = float4(inst.r, inst.g, inst.b, inst.a);
        out.clipRect = float4(inst.clipX, inst.clipY, inst.clipW, inst.clipH);
        out.quadBounds = float4(inst.x, inst.y, inst.width, inst.height);
        out.maskOffset = float2(inst.maskOffsetX, inst.maskOffsetY);
        out.cornerRadius = inst.cornerRadius;
        out.kind = inst.kind;
        out.flags = inst.flags;
        return out;
    }

    fragment float4 solidRectFragment(
        QuadVertexOut in [[stage_in]],
        texture2d<float> clipMask [[texture(1)]]
    ) {
        if (polymerOutsideClip(in.pixelPos, in.clipRect)) { discard_fragment(); }
        float cov = polymerRoundedRectCoverage(in.pixelPos, in.quadBounds, in.cornerRadius);
        return in.color * (cov * polymerClipMask(in, clipMask));
    }

    fragment float4 glyphFragment(
        QuadVertexOut in [[stage_in]],
        texture2d<float> glyphAtlas [[texture(0)]],
        texture2d<float> clipMask [[texture(1)]],
        sampler linearSampler [[sampler(0)]]
    ) {
        if (polymerOutsideClip(in.pixelPos, in.clipRect)) { discard_fragment(); }
        float cov = glyphAtlas.sample(linearSampler, in.uv).r;
        return in.color * (cov * polymerClipMask(in, clipMask));
    }

    fragment float4 imageFragment(
        QuadVertexOut in [[stage_in]],
        texture2d<float> imageTex [[texture(0)]],
        texture2d<float> clipMask [[texture(1)]],
        sampler linearSampler [[sampler(0)]]
    ) {
        if (polymerOutsideClip(in.pixelPos, in.clipRect)) { discard_fragment(); }
        float4 texel = imageTex.sample(linearSampler, in.uv);
        float4 premul = float4(texel.rgb * texel.a, texel.a);
        float cov = polymerRoundedRectCoverage(in.pixelPos, in.quadBounds, in.cornerRadius);
        return premul * (in.color.a * cov * polymerClipMask(in, clipMask));
    }

    fragment float4 pathCoverageFragment(
        QuadVertexOut in [[stage_in]],
        texture2d<float> pathAtlas [[texture(0)]],
        texture2d<float> clipMask [[texture(1)]],
        sampler linearSampler [[sampler(0)]]
    ) {
        if (polymerOutsideClip(in.pixelPos, in.clipRect)) { discard_fragment(); }
        float cov = pathAtlas.sample(linearSampler, in.uv).r;
        return in.color * (cov * polymerClipMask(in, clipMask));
    }

    // Backdrop blur. Each pass draws one triangle covering the viewport; the scissor
    // limits it. Pass n reads texture(0) at the same pixel of the box-sized texture.
    vertex float4 blurVertex(uint vertexID [[vertex_id]]) {
        float2 p = float2(float((vertexID << 1) & 2u), float(vertexID & 2u));
        return float4(p * 2.0 - 1.0, 0.0, 1.0);
    }

    // One box pass of radius p.radius along one axis, clamped at the box edges (as Canvas).
    fragment float4 blurBoxFragment(
        float4 position [[position]],
        texture2d<float> source [[texture(0)]],
        constant GPUBlurParams& p [[buffer(0)]]
    ) {
        int2 t = int2(position.xy);
        int2 stepDir = p.horizontal != 0 ? int2(1, 0) : int2(0, 1);
        int2 last = int2(p.boxW - 1, p.boxH - 1);
        float4 sum = float4(0.0);
        for (int d = -p.radius; d <= p.radius; d++) {
            int2 s = clamp(t + stepDir * d, int2(0), last);
            sum += source.read(uint2(s));
        }
        return sum / float(2 * p.radius + 1);
    }

    // Writes the blurred box back into the target, mixed by the clip mask if any.
    fragment float4 blurResolveFragment(
        float4 position [[position]],
        texture2d<float> blurred [[texture(0)]],
        texture2d<float> original [[texture(1)]],
        texture2d<float> clipMask [[texture(2)]],
        constant GPUBlurParams& p [[buffer(0)]]
    ) {
        int2 px = int2(position.xy);
        uint2 t = uint2(px - int2(p.boxX, p.boxY));
        float4 b = blurred.read(t);
        if (p.hasMask == 0) { return b; }
        float m = clipMask.read(uint2(px + int2(p.maskOffsetX, p.maskOffsetY))).r;
        if (m <= 0.0) { discard_fragment(); }
        return mix(original.read(t), b, m);
    }
    """

    /// The same shaders in HLSL for Direct3D 12 (Shader Model 5.1, compiled with
    /// `D3DCompile`, which ships with Windows). Root signature: b0 = 4 root constants
    /// (`GPUShaderUniforms`), t0 = instance buffer (root SRV), t1/t2/t3 = texture tables,
    /// b1 = 12 root constants (`GPUBlurParams`), s0 = static linear clamp sampler.
    public static let d3d12HLSL: String = """
    cbuffer GPUShaderUniforms : register(b0) {
        float viewportWidth;
        float viewportHeight;
        float scale;
        float time;
    };

    // Same layout as GPUBlurParams; prefixed because cbuffer members are globals.
    cbuffer GPUBlurParams : register(b1) {
        int blurBoxX;
        int blurBoxY;
        int blurBoxW;
        int blurBoxH;
        int blurPassRadius;
        int blurHorizontal;
        int blurMaskOffsetX;
        int blurMaskOffsetY;
        int blurHasMask;
        int blurPad0;
        int blurPad1;
        int blurPad2;
    };

    struct GPUQuadInstance {
        uint kind;
        float x;
        float y;
        float width;
        float height;
        float u0;
        float v0;
        float u1;
        float v1;
        float r;
        float g;
        float b;
        float a;
        float clipX;
        float clipY;
        float clipW;
        float clipH;
        float cornerRadius;
        float blurRadius;
        uint flags;
        float maskOffsetX;
        float maskOffsetY;
    };

    StructuredBuffer<GPUQuadInstance> gInstances : register(t0);
    Texture2D<float4> gTexture : register(t1);
    Texture2D<float4> gTexture2 : register(t2);
    Texture2D<float4> gTexture3 : register(t3);
    SamplerState gSampler : register(s0);

    struct PSInput {
        float4 position : SV_Position;
        float2 pixelPos : TEXCOORD0;
        float2 uv : TEXCOORD1;
        float4 color : COLOR0;
        float4 clipRect : TEXCOORD2;
        float4 quadBounds : TEXCOORD3;
        float2 maskOffset : TEXCOORD4;
        float cornerRadius : TEXCOORD5;
        nointerpolation uint kind : TEXCOORD6;
        nointerpolation uint flags : TEXCOORD7;
    };

    static const float2 kQuadCorners[6] = {
        float2(0.0, 0.0),
        float2(1.0, 0.0),
        float2(0.0, 1.0),
        float2(1.0, 0.0),
        float2(1.0, 1.0),
        float2(0.0, 1.0)
    };

    bool PolymerOutsideClip(float2 p, float4 clipRect) {
        return p.x < clipRect.x || p.y < clipRect.y ||
               p.x >= (clipRect.x + clipRect.z) || p.y >= (clipRect.y + clipRect.w);
    }

    float PolymerRoundedRectCoverage(float2 p, float4 rect, float radius) {
        if (radius <= 0.0) { return 1.0; }
        float2 halfSize = rect.zw * 0.5;
        float r = min(radius, min(halfSize.x, halfSize.y));
        float2 center = rect.xy + halfSize;
        float2 q = abs(p - center) - (halfSize - float2(r, r));
        float dist = length(max(q, float2(0.0, 0.0))) + min(max(q.x, q.y), 0.0) - r;
        return saturate(0.5 - dist);
    }

    // Clip-path coverage of this pixel from t2 (1 when the instance has no clip mask).
    float PolymerClipMask(PSInput input) {
        if ((input.flags & 1u) == 0u) { return 1.0; }
        int2 t = int2(floor(input.position.xy + input.maskOffset));
        return gTexture2.Load(int3(t, 0)).r;
    }

    PSInput quadVertex(uint vertexID : SV_VertexID, uint instanceID : SV_InstanceID) {
        GPUQuadInstance inst = gInstances[instanceID];
        float2 corner = kQuadCorners[vertexID % 6];
        float2 px = float2(inst.x, inst.y) + corner * float2(inst.width, inst.height);

        float ndcX = (px.x / max(viewportWidth, 1.0)) * 2.0 - 1.0;
        float ndcY = 1.0 - (px.y / max(viewportHeight, 1.0)) * 2.0;

        PSInput output;
        output.position = float4(ndcX, ndcY, 0.0, 1.0);
        output.pixelPos = px;
        output.uv = lerp(float2(inst.u0, inst.v0), float2(inst.u1, inst.v1), corner);
        output.color = float4(inst.r, inst.g, inst.b, inst.a);
        output.clipRect = float4(inst.clipX, inst.clipY, inst.clipW, inst.clipH);
        output.quadBounds = float4(inst.x, inst.y, inst.width, inst.height);
        output.maskOffset = float2(inst.maskOffsetX, inst.maskOffsetY);
        output.cornerRadius = inst.cornerRadius;
        output.kind = inst.kind;
        output.flags = inst.flags;
        return output;
    }

    float4 solidRectFragment(PSInput input) : SV_Target {
        if (PolymerOutsideClip(input.pixelPos, input.clipRect)) { discard; }
        float cov = PolymerRoundedRectCoverage(input.pixelPos, input.quadBounds, input.cornerRadius);
        return input.color * (cov * PolymerClipMask(input));
    }

    float4 glyphFragment(PSInput input) : SV_Target {
        if (PolymerOutsideClip(input.pixelPos, input.clipRect)) { discard; }
        float cov = gTexture.Sample(gSampler, input.uv).r;
        return input.color * (cov * PolymerClipMask(input));
    }

    float4 imageFragment(PSInput input) : SV_Target {
        if (PolymerOutsideClip(input.pixelPos, input.clipRect)) { discard; }
        float4 texel = gTexture.Sample(gSampler, input.uv);
        float4 premul = float4(texel.rgb * texel.a, texel.a);
        float cov = PolymerRoundedRectCoverage(input.pixelPos, input.quadBounds, input.cornerRadius);
        return premul * (input.color.a * cov * PolymerClipMask(input));
    }

    float4 pathCoverageFragment(PSInput input) : SV_Target {
        if (PolymerOutsideClip(input.pixelPos, input.clipRect)) { discard; }
        float cov = gTexture.Sample(gSampler, input.uv).r;
        return input.color * (cov * PolymerClipMask(input));
    }

    float4 blurVertex(uint vertexID : SV_VertexID) : SV_Position {
        float2 p = float2(float((vertexID << 1) & 2u), float(vertexID & 2u));
        return float4(p.x * 2.0 - 1.0, 1.0 - p.y * 2.0, 0.0, 1.0);
    }

    float4 blurBoxFragment(float4 position : SV_Position) : SV_Target {
        int2 t = int2(position.xy);
        int2 stepDir = blurHorizontal != 0 ? int2(1, 0) : int2(0, 1);
        int2 last = int2(blurBoxW - 1, blurBoxH - 1);
        float4 sum = float4(0.0, 0.0, 0.0, 0.0);
        for (int d = -blurPassRadius; d <= blurPassRadius; d++) {
            int2 s = clamp(t + stepDir * d, int2(0, 0), last);
            sum += gTexture.Load(int3(s, 0));
        }
        return sum / float(2 * blurPassRadius + 1);
    }

    float4 blurResolveFragment(float4 position : SV_Position) : SV_Target {
        int2 px = int2(position.xy);
        int3 t = int3(px - int2(blurBoxX, blurBoxY), 0);
        float4 b = gTexture.Load(t);
        if (blurHasMask == 0) { return b; }
        float m = gTexture3.Load(int3(px + int2(blurMaskOffsetX, blurMaskOffsetY), 0)).r;
        if (m <= 0.0) { discard; }
        return lerp(gTexture2.Load(t), b, m);
    }
    """

    /// Validates that Swift `GPUShaderUniforms`, `GPUQuadInstance` and `GPUBlurParams`
    /// memory layouts match the tightly-packed 4-byte structs declared in MSL and HLSL,
    /// that `kind` really is the 4-byte `uint` at offset 0, and that both sources define
    /// every entry point.
    public static func validateLayouts() -> Bool {
        guard MemoryLayout<GPUShaderUniforms>.size == 16,
              MemoryLayout<GPUShaderUniforms>.stride == 16,
              MemoryLayout<GPUShaderUniforms>.offset(of: \.viewportWidth) == 0,
              MemoryLayout<GPUShaderUniforms>.offset(of: \.viewportHeight) == 4,
              MemoryLayout<GPUShaderUniforms>.offset(of: \.scale) == 8,
              MemoryLayout<GPUShaderUniforms>.offset(of: \.time) == 12 else {
            return false
        }

        typealias Q = GPUQuadInstance
        let quadFields: [(PartialKeyPath<Q>, Int)] = [
            (\Q.kindRaw, 0), (\Q.x, 4), (\Q.y, 8), (\Q.width, 12), (\Q.height, 16),
            (\Q.u0, 20), (\Q.v0, 24), (\Q.u1, 28), (\Q.v1, 32),
            (\Q.r, 36), (\Q.g, 40), (\Q.b, 44), (\Q.a, 48),
            (\Q.clipX, 52), (\Q.clipY, 56), (\Q.clipW, 60), (\Q.clipH, 64),
            (\Q.cornerRadius, 68), (\Q.blurRadius, 72),
            (\Q.flags, 76), (\Q.maskOffsetX, 80), (\Q.maskOffsetY, 84),
        ]
        guard MemoryLayout<Q>.size == 88, MemoryLayout<Q>.stride == 88, MemoryLayout<Q>.alignment == 4,
              MemoryLayout<UInt32>.size == 4 else { return false }
        for (path, offset) in quadFields where MemoryLayout<Q>.offset(of: path) != offset {
            return false
        }
        // The bytes the GPU reads as `uint kind` are exactly the raw value.
        let probe = Q(kind: .backdropBlur, x: 0, y: 0, width: 0, height: 0, r: 0, g: 0, b: 0, a: 0,
                      clip: PixelRect(x: 0, y: 0, width: 0, height: 0))
        let kindWord = withUnsafeBytes(of: probe) { $0.load(fromByteOffset: 0, as: UInt32.self) }
        guard kindWord == GPUQuadInstance.Kind.backdropBlur.rawValue else { return false }

        guard MemoryLayout<GPUBlurParams>.size == 48, MemoryLayout<GPUBlurParams>.stride == 48,
              MemoryLayout<GPUBlurParams>.offset(of: \.radius) == 16,
              MemoryLayout<GPUBlurParams>.offset(of: \.hasMask) == 32 else { return false }

        for token in ["#include <metal_stdlib>", "struct GPUShaderUniforms", "struct GPUQuadInstance",
                      "struct GPUBlurParams", "uint flags;"] + entryPoints where !metalMSL.contains(token) {
            return false
        }
        for token in ["cbuffer GPUShaderUniforms", "cbuffer GPUBlurParams", "struct GPUQuadInstance",
                      "uint flags;", "SV_VertexID", "SV_InstanceID"] + entryPoints where !d3d12HLSL.contains(token) {
            return false
        }
        return true
    }
}

// MARK: - Software GPU Rasterizer

/// Reference software implementation of Polymer's instanced GPU quad pipeline.
/// Executes a `CompiledFrame` directly against `GlyphAtlas`, optional `pathAtlas`,
/// and bound RGBA image textures into a `PolymerRender.Bitmap` for deterministic
/// pixel-parity verification against CPU `PolymerRender.Canvas`.
public enum SoftwareGPURasterizer {
    private struct MaskSource {
        var width: Int
        var height: Int
        var pixels: [UInt8]
    }

    private struct RGBASource {
        var width: Int
        var height: Int
        var pixels: [UInt8]
    }

    public static func rasterize(
        frame: CompiledFrame,
        glyphAtlas: GlyphAtlas,
        pathAtlas: GlyphAtlasPage? = nil,
        images: [UInt64: Bitmap] = [:],
        device: RecordingGPUDevice? = nil,
        background: Color = .clear
    ) -> Bitmap {
        let w = frame.width
        let h = frame.height
        guard w > 0 && h > 0 else { return Bitmap(width: 0, height: 0) }

        let bgA = Float(background.opacity)
        let bgR = Float(background.red) * bgA
        let bgG = Float(background.green) * bgA
        let bgB = Float(background.blue) * bgA

        var fb = [Float](repeating: 0, count: w * h * 4)
        if bgA > 0 {
            for i in stride(from: 0, to: fb.count, by: 4) {
                fb[i] = bgR
                fb[i + 1] = bgG
                fb[i + 2] = bgB
                fb[i + 3] = bgA
            }
        }

        @inline(__always)
        func blendPremultiplied(_ idx: Int, _ r: Float, _ g: Float, _ b: Float, _ a: Float) {
            guard a > 0 else { return }
            let k = 1.0 - a
            fb[idx] = r + fb[idx] * k
            fb[idx + 1] = g + fb[idx + 1] * k
            fb[idx + 2] = b + fb[idx + 2] * k
            fb[idx + 3] = a + fb[idx + 3] * k
        }

        func resolveMask(textureID: UInt64, isPath: Bool) -> MaskSource? {
            if let devTex = device?.textures[textureID], devTex.format == .r8Unorm {
                return MaskSource(width: devTex.width, height: devTex.height, pixels: devTex.pixels)
            }
            if isPath, let pathAtlas {
                if pathAtlas.texture?.id == textureID || textureID == 9_000 {
                    return MaskSource(width: pathAtlas.width, height: pathAtlas.height, pixels: pathAtlas.pixels)
                }
            }
            for page in glyphAtlas.pages {
                if page.texture?.id == textureID {
                    return MaskSource(width: page.width, height: page.height, pixels: page.pixels)
                }
            }
            if textureID >= 1_000 {
                let pageIdx = Int(textureID - 1_000)
                if pageIdx >= 0 && pageIdx < glyphAtlas.pages.count {
                    let p = glyphAtlas.pages[pageIdx]
                    return MaskSource(width: p.width, height: p.height, pixels: p.pixels)
                }
            }
            if let pathAtlas, textureID == 9_000 {
                return MaskSource(width: pathAtlas.width, height: pathAtlas.height, pixels: pathAtlas.pixels)
            }
            return nil
        }

        func resolveRGBA(textureID: UInt64) -> RGBASource? {
            if let bmp = images[textureID] {
                return RGBASource(width: bmp.width, height: bmp.height, pixels: bmp.pixels)
            }
            if let devTex = device?.textures[textureID], devTex.format == .rgba8Unorm {
                return RGBASource(width: devTex.width, height: devTex.height, pixels: devTex.pixels)
            }
            return nil
        }

        for batch in frame.batches {
            let sx0 = max(0, batch.scissor.x)
            let sy0 = max(0, batch.scissor.y)
            let sx1 = min(w, batch.scissor.x + batch.scissor.width)
            let sy1 = min(h, batch.scissor.y + batch.scissor.height)
            guard sx0 < sx1 && sy0 < sy1 else { continue }

            // Clip mask for masked instances (texel = pixel + the instance's mask offset).
            let clipMask: MaskSource? = batch.maskTextureID != 0 ? resolveMask(textureID: batch.maskTextureID, isPath: true) : nil
            let batchMask: MaskSource?
            let batchImage: RGBASource?
            switch batch.kind {
            case .glyph:
                batchMask = resolveMask(textureID: batch.textureID, isPath: false)
                batchImage = nil
            case .pathCoverage:
                batchMask = resolveMask(textureID: batch.textureID, isPath: true)
                batchImage = nil
            case .image:
                batchMask = nil
                batchImage = resolveRGBA(textureID: batch.textureID)
            case .solidRect, .backdropBlur:
                batchMask = nil
                batchImage = nil
            }

            for inst in batch.instances {
                let icx0 = max(sx0, Int(Double(inst.clipX).rounded(.down)))
                let icy0 = max(sy0, Int(Double(inst.clipY).rounded(.down)))
                let icx1 = min(sx1, Int(Double(inst.clipX + inst.clipW).rounded(.up)))
                let icy1 = min(sy1, Int(Double(inst.clipY + inst.clipH).rounded(.up)))
                guard icx0 < icx1 && icy0 < icy1 else { continue }

                let x0 = Double(inst.x)
                let y0 = Double(inst.y)
                let x1 = x0 + Double(inst.width)
                let y1 = y0 + Double(inst.height)
                let dw = x1 - x0
                let dh = y1 - y0
                guard dw > 0 && dh > 0 else { continue }

                let ix0 = max(icx0, Int(x0.rounded(.down)))
                let iy0 = max(icy0, Int(y0.rounded(.down)))
                let ix1 = min(icx1, Int(x1.rounded(.up)))
                let iy1 = min(icy1, Int(y1.rounded(.up)))
                guard ix0 < ix1 && iy0 < iy1 else { continue }

                let masked = inst.hasClipMask
                if masked && clipMask == nil { continue }
                let maskDX = Int(inst.maskOffsetX), maskDY = Int(inst.maskOffsetY)
                @inline(__always)
                func clipCoverage(_ px: Int, _ py: Int) -> Float {
                    guard masked, let m = clipMask else { return 1 }
                    let tx = px + maskDX, ty = py + maskDY
                    guard tx >= 0, ty >= 0, tx < m.width, ty < m.height else { return 0 }
                    return Float(m.pixels[ty * m.width + tx]) * (1.0 / 255.0)
                }

                switch inst.kind {
                case .solidRect:
                    let cr = Double(inst.cornerRadius)
                    for py in iy0..<iy1 {
                        let cy = min(Double(py + 1), y1) - max(Double(py), y0)
                        for px in ix0..<ix1 {
                            let cx = min(Double(px + 1), x1) - max(Double(px), x0)
                            var cov = Float(cx * cy) * clipCoverage(px, py)
                            if cr > 0 {
                                cov *= roundedRectCoverage(px: Double(px) + 0.5, py: Double(py) + 0.5, x0: x0, y0: y0, w: dw, h: dh, r: cr)
                            }
                            if cov > 0 {
                                blendPremultiplied((py * w + px) * 4, inst.r * cov, inst.g * cov, inst.b * cov, inst.a * cov)
                            }
                        }
                    }

                case .glyph, .pathCoverage:
                    guard let mask = batchMask else { continue }
                    let uMin = Double(inst.u0) * Double(mask.width)
                    let vMin = Double(inst.v0) * Double(mask.height)
                    let uSpan = Double(inst.u1 - inst.u0) * Double(mask.width)
                    let vSpan = Double(inst.v1 - inst.v0) * Double(mask.height)
                    let rectMinX = Int(uMin.rounded())
                    let rectMinY = Int(vMin.rounded())
                    let rectMaxX = max(rectMinX, Int((uMin + uSpan).rounded()) - 1)
                    let rectMaxY = max(rectMinY, Int((vMin + vSpan).rounded()) - 1)
                    let inv255: Float = 1.0 / 255.0

                    @inline(__always)
                    func sampleMaskTexel(_ tx: Int, _ ty: Int) -> Float {
                        guard tx >= rectMinX && tx <= rectMaxX && ty >= rectMinY && ty <= rectMaxY,
                              tx >= 0 && tx < mask.width && ty >= 0 && ty < mask.height else {
                            return 0.0
                        }
                        return Float(mask.pixels[ty * mask.width + tx]) * inv255
                    }

                    for py in iy0..<iy1 {
                        let ay = vMin + ((Double(py) + 0.5 - y0) / dh) * vSpan
                        let fy = ay - 0.5
                        let yA = Int(fy.rounded(.down))
                        let ty = Float(fy - Double(yA))
                        for px in ix0..<ix1 {
                            let ax = uMin + ((Double(px) + 0.5 - x0) / dw) * uSpan
                            let fx = ax - 0.5
                            let xA = Int(fx.rounded(.down))
                            let tx = Float(fx - Double(xA))
                            let c00 = sampleMaskTexel(xA, yA)
                            let c10 = sampleMaskTexel(xA + 1, yA)
                            let c01 = sampleMaskTexel(xA, yA + 1)
                            let c11 = sampleMaskTexel(xA + 1, yA + 1)
                            let cov = (c00 * (1 - tx) * (1 - ty)
                                + c10 * tx * (1 - ty)
                                + c01 * (1 - tx) * ty
                                + c11 * tx * ty) * clipCoverage(px, py)
                            if cov > 0 {
                                blendPremultiplied((py * w + px) * 4, inst.r * cov, inst.g * cov, inst.b * cov, inst.a * cov)
                            }
                        }
                    }

                case .image:
                    guard let img = batchImage, img.width > 0, img.height > 0 else { continue }
                    let sw = img.width
                    let sh = img.height
                    let uMin = Double(inst.u0) * Double(sw)
                    let vMin = Double(inst.v0) * Double(sh)
                    let uSpan = Double(inst.u1 - inst.u0) * Double(sw)
                    let vSpan = Double(inst.v1 - inst.v0) * Double(sh)
                    let inv255: Float = 1.0 / 255.0
                    let op = inst.a

                    @inline(__always)
                    func samplePremul(_ sx: Int, _ sy: Int) -> (Float, Float, Float, Float) {
                        let cx = min(max(sx, 0), sw - 1)
                        let cy = min(max(sy, 0), sh - 1)
                        let o = (cy * sw + cx) * 4
                        let a = Float(img.pixels[o + 3]) * inv255
                        return (
                            Float(img.pixels[o]) * inv255 * a,
                            Float(img.pixels[o + 1]) * inv255 * a,
                            Float(img.pixels[o + 2]) * inv255 * a,
                            a
                        )
                    }

                    for py in iy0..<iy1 {
                        let cy = min(Double(py + 1), y1) - max(Double(py), y0)
                        let v = vMin + ((Double(py) + 0.5 - y0) / dh) * vSpan
                        let fy = v - 0.5
                        let yA = Int(fy.rounded(.down))
                        let ty = Float(fy - Double(yA))
                        for px in ix0..<ix1 {
                            let cx = min(Double(px + 1), x1) - max(Double(px), x0)
                            let cov = Float(cx * cy) * op * clipCoverage(px, py)
                            guard cov > 0 else { continue }
                            let u = uMin + ((Double(px) + 0.5 - x0) / dw) * uSpan
                            let fx = u - 0.5
                            let xA = Int(fx.rounded(.down))
                            let tx = Float(fx - Double(xA))
                            let p00 = samplePremul(xA, yA)
                            let p10 = samplePremul(xA + 1, yA)
                            let p01 = samplePremul(xA, yA + 1)
                            let p11 = samplePremul(xA + 1, yA + 1)
                            let w00 = (1 - tx) * (1 - ty)
                            let w10 = tx * (1 - ty)
                            let w01 = (1 - tx) * ty
                            let w11 = tx * ty
                            let r = p00.0 * w00 + p10.0 * w10 + p01.0 * w01 + p11.0 * w11
                            let g = p00.1 * w00 + p10.1 * w10 + p01.1 * w01 + p11.1 * w11
                            let b = p00.2 * w00 + p10.2 * w10 + p01.2 * w01 + p11.2 * w11
                            let a = p00.3 * w00 + p10.3 * w10 + p01.3 * w01 + p11.3 * w11
                            blendPremultiplied((py * w + px) * 4, r * cov, g * cov, b * cov, a * cov)
                        }
                    }

                case .backdropBlur:
                    let sigma = Double(inst.blurRadius)
                    guard sigma > 0 else { continue }
                    let box = PixelRect(x: Int(inst.x), y: Int(inst.y), width: Int(inst.width), height: Int(inst.height))
                        .clamped(to: PixelRect(x: 0, y: 0, width: w, height: h))
                    let write = PixelRect(x: icx0, y: icy0, width: icx1 - icx0, height: icy1 - icy0).clamped(to: box)
                    guard !box.isEmpty, !write.isEmpty else { continue }
                    applyBackdropBlur(fb: &fb, width: w, box: box, write: write, sigma: sigma, coverage: clipCoverage)
                }
            }
        }

        // Convert premultiplied sRGB float buffer to straight-alpha 8-bit Bitmap (identical to Canvas.bitmap).
        var out = [UInt8](repeating: 0, count: w * h * 4)
        for i in stride(from: 0, to: fb.count, by: 4) {
            let a = fb[i + 3]
            let inv: Float = a > 0 ? 1.0 / a : 0.0
            for c in 0..<3 {
                out[i + c] = UInt8(min(max(fb[i + c] * inv * 255.0 + 0.5, 0.0), 255.0))
            }
            out[i + 3] = UInt8(min(max(a * 255.0 + 0.5, 0.0), 255.0))
        }
        return Bitmap(width: w, height: h, pixels: out)
    }

    private static func roundedRectCoverage(px: Double, py: Double, x0: Double, y0: Double, w: Double, h: Double, r: Double) -> Float {
        let halfW = w * 0.5
        let halfH = h * 0.5
        let rad = min(r, min(halfW, halfH))
        let cx = x0 + halfW
        let cy = y0 + halfH
        let qx = abs(px - cx) - (halfW - rad)
        let qy = abs(py - cy) - (halfH - rad)
        let ox = max(qx, 0.0)
        let oy = max(qy, 0.0)
        let dist = (ox * ox + oy * oy).squareRoot() + min(max(qx, qy), 0.0) - rad
        return Float(min(max(0.5 - dist, 0.0), 1.0))
    }

    /// Canvas's backdrop blur: three box passes over `box` (clamped at its edges), written
    /// back inside `write`, mixed by `coverage` (pixels with coverage 0 untouched).
    private static func applyBackdropBlur(fb: inout [Float], width: Int, box: PixelRect, write: PixelRect,
                                          sigma: Double, coverage: (Int, Int) -> Float) {
        let radii = Canvas.gaussBoxRadii(sigma: sigma)
        let bw = box.width
        let bh = box.height
        var bufA = [Float](repeating: 0, count: bw * bh * 4)
        var bufB = [Float](repeating: 0, count: bw * bh * 4)
        for y in 0..<bh {
            let srcRow = ((box.y + y) * width + box.x) * 4
            let dstRow = y * bw * 4
            for i in 0..<(bw * 4) { bufA[dstRow + i] = fb[srcRow + i] }
        }
        for r in [radii.0, radii.1, radii.2] where r > 0 {
            let inv = Float(1.0) / Float(2 * r + 1)
            for y in 0..<bh {
                let row = y * bw * 4
                for x in 0..<bw {
                    var a0: Float = 0, a1: Float = 0, a2: Float = 0, a3: Float = 0
                    for d in -r...r {
                        let sx = min(max(x + d, 0), bw - 1)
                        let o = row + sx * 4
                        a0 += bufA[o]; a1 += bufA[o + 1]; a2 += bufA[o + 2]; a3 += bufA[o + 3]
                    }
                    let o = row + x * 4
                    bufB[o] = a0 * inv; bufB[o + 1] = a1 * inv; bufB[o + 2] = a2 * inv; bufB[o + 3] = a3 * inv
                }
            }
            for x in 0..<bw {
                for y in 0..<bh {
                    var a0: Float = 0, a1: Float = 0, a2: Float = 0, a3: Float = 0
                    for d in -r...r {
                        let sy = min(max(y + d, 0), bh - 1)
                        let o = (sy * bw + x) * 4
                        a0 += bufB[o]; a1 += bufB[o + 1]; a2 += bufB[o + 2]; a3 += bufB[o + 3]
                    }
                    let o = (y * bw + x) * 4
                    bufA[o] = a0 * inv; bufA[o + 1] = a1 * inv; bufA[o + 2] = a2 * inv; bufA[o + 3] = a3 * inv
                }
            }
        }
        for y in write.y..<(write.y + write.height) {
            for x in write.x..<(write.x + write.width) {
                let m = coverage(x, y)
                guard m > 0 else { continue }
                let dst = (y * width + x) * 4
                let src = ((y - box.y) * bw + (x - box.x)) * 4
                for c in 0..<4 { fb[dst + c] = fb[dst + c] * (1 - m) + bufA[src + c] * m }
            }
        }
    }
}
