Shader "Pixel Lighting/Normal Mapped Sprite"
{
    Properties
    {
        // SpriteRenderer 会把当前精灵的纹理通过 PerRendererData 传进来，
        // 所以这里不需要在材质面板手动指定。
        [PerRendererData] _MainTex ("Sprite", 2D) = "white" {}

        // 法线图。NoScaleOffset 表示它不跟随 SpriteRenderer 的 Tiling/Offset。
        // 这张图必须在导入设置里取消 sRGB，按线性数据读取。
        [NoScaleOffset] _NormalMap ("Normal RGB (Linear)", 2D) = "bump" {}

        // 以下参数由 PixelPointLight / LightingDemo 脚本在运行时设置，
        // 不在 Inspector 里暴露，避免手动改乱。
        [HideInInspector] _LightPosition ("Light Position (pixels)", Vector) = (0, 0, 0, 0)
        [HideInInspector] _PixelSize ("World Units Per Pixel", Vector) = (1, 1, 1, 0)
        [HideInInspector] _LightColor ("Light Color", Color) = (1, 1, 1, 1)
        [HideInInspector] _Intensity ("Intensity", Float) = 0
        [HideInInspector] _Ambient ("Ambient", Color) = (0.3, 0.37, 0.53, 1)
        [HideInInspector] _View ("View", Float) = 4
    }

    SubShader
    {
        // 透明队列，2D 精灵通常放在 Transparent 里。
        Tags { "Queue"="Transparent" "RenderType"="Transparent" "RenderPipeline"="UniversalPipeline" }

        // 颜色通道：标准非预乘 alpha 混合。
        // Alpha 通道单独用 One OneMinusSrcAlpha，保证 alpha 按 over 合成，
        // 而不是被 SrcAlpha 再乘一次。
        Blend SrcAlpha OneMinusSrcAlpha, One OneMinusSrcAlpha

        // 2D 精灵可能被翻转，双面渲染避免背面剔除。
        Cull Off

        // 透明物体不写深度，避免遮挡后面的透明像素。
        ZWrite Off

        Pass
        {
            // 让 URP 2D Renderer 在 2D 透明阶段绘制这个 Pass。
            // 注意：光照完全由本 Shader 手算，不依赖 URP 的 Light2D。
            Tags { "LightMode"="Universal2D" }

            HLSLPROGRAM
            #pragma vertex Vert
            #pragma fragment Frag

            // Core2D.hlsl 提供 COMMON_2D_INPUTS/OUTPUTS、UnityFlipSprite、
            // unity_SpriteProps、unity_SpriteColor 等 2D 精灵相关工具。
            #include "Packages/com.unity.render-pipelines.universal/Shaders/2D/Include/Core2D.hlsl"
            // Color.hlsl 提供 SRGBToLinear / LinearToSRGB 等颜色空间转换。
            #include "Packages/com.unity.render-pipelines.core/ShaderLibrary/Color.hlsl"

            TEXTURE2D(_MainTex);
            SAMPLER(sampler_MainTex);

            TEXTURE2D(_NormalMap);
            SAMPLER(sampler_NormalMap);

            // Unity 自动设置的纹理尺寸：
            // xy = (1/width, 1/height)，zw = (width, height)。
            // 这里放在 CBUFFER 外；2D Sprite 一般没问题，
            // 若项目严格启用 SRP Batcher 并发现不兼容，可考虑移入 CBUFFER。
            float4 _MainTex_TexelSize;

            // SRP Batcher 的 per-material 常量缓冲区。
            // 所有材质级参数都应放在这里，保证同一 Shader 的材质可合批。
            CBUFFER_START(UnityPerMaterial)
                float4 _LightPosition;   // xyz = 光源位置，单位是“像素坐标”
                float4 _PixelSize;       // xyz = 每个像素对应多少世界单位
                half4 _LightColor;       // rgb = 光源颜色
                half4 _Ambient;          // rgb = 环境光
                float _Intensity;        // 光源强度
                float _View;             // 0 原图 / 1 法线 / 2 点积 / 3 衰减 / 4 最终
            CBUFFER_END

            struct Attributes
            {
                COMMON_2D_INPUTS          // positionOS、uv 等
                half4 color : COLOR;      // 顶点色
            };

            struct Varyings
            {
                COMMON_2D_OUTPUTS         // positionCS、uv 等
                half4 color : COLOR;      // 传递到片元的 tint
            };

            Varyings Vert(Attributes input)
            {
                Varyings output = (Varyings)0;

                // 支持 GPU Instancing。
                UNITY_SETUP_INSTANCE_ID(input);

                // 支持 VR 立体渲染。
                UNITY_INITIALIZE_VERTEX_OUTPUT_STEREO(output);

                // 处理 SpriteRenderer 的 flipX / flipY。
                float3 position = UnityFlipSprite(input.positionOS, unity_SpriteProps.xy);

                // 对象空间 → 裁剪空间。
                output.positionCS = TransformObjectToHClip(position);

                // UV 直接传递。
                output.uv = input.uv;

                // 顶点色 × SpriteRenderer.color，作为最终 tint。
                output.color = input.color * unity_SpriteColor;

                return output;
            }

            half4 Frag(Varyings input) : SV_Target
            {
                // ------------------------------------------------------------
                // 1. 像素中心吸附
                // ------------------------------------------------------------
                // input.uv 在 [0,1] 内，乘以纹理宽高得到像素坐标；
                // floor 取整到像素索引，+0.5 取像素中心。
                // 这样同一像素被放大后仍然只采样一个 texel，形成像素块。
                float2 pixel = floor(input.uv * _MainTex_TexelSize.zw) + 0.5;

                // 用像素中心反算 UV，保证两张图采样到同一个像素。
                float2 uv = pixel * _MainTex_TexelSize.xy;

                // 原色采样，并乘上顶点色/SpriteRenderer 的 tint。
                // _MainTex 是 sRGB 导入，采样时自动解码到线性空间。
                half4 albedo = SAMPLE_TEXTURE2D(_MainTex, sampler_MainTex, uv) * input.color;

                // 法线图采样。法线图是线性导入，采样值就是原始 RGB/255，
                // 不会做 sRGB 解码，这正是方向数据需要的。
                float4 encoded = SAMPLE_TEXTURE2D(_NormalMap, sampler_NormalMap, uv);

                // ------------------------------------------------------------
                // 2. 法线解码：RGB [0,1] → 方向 [-1,1]
                // ------------------------------------------------------------
                // encoded.a > 0 表示这是有效的不透明法线像素；
                // 透明边缘的 RGB 可能未定义，默认朝观察者 (0,0,1)。
                float3 normal = encoded.a > 0
                    ? normalize(encoded.rgb * 2.0 - 1.0)
                    : float3(0, 0, 1);

                // ------------------------------------------------------------
                // 3. 光照方向 L
                // ------------------------------------------------------------
                // _LightPosition.xyz 和 pixel 都是“像素坐标”，
                // 像素 z = 0，光源 z 表示光源高度。
                // 相减后乘以 _PixelSize.xyz，把像素单位转成世界单位。
                // abs 防止负的像素尺寸（例如翻转时）影响距离。
                float3 toLight = (_LightPosition.xyz - float3(pixel, 0)) * abs(_PixelSize.xyz);

                // 距离平方。max 防止光源和像素重合时除零/rsqrt(0)。
                float distanceSq = max(dot(toLight, toLight), 0.0001);

                // 用 rsqrt 快速归一化：L = toLight / sqrt(distanceSq)。
                float3 lightDir = toLight * rsqrt(distanceSq);

                // ------------------------------------------------------------
                // 4. 点积受光 + 距离平方反比衰减
                // ------------------------------------------------------------
                // 点积：N·L，背面为 0。
                float diffuse = max(dot(normal, lightDir), 0.0);

                // 平方反比衰减：Intensity / Distance²。
                // 没有上限，光源很近时可能很大，最终颜色由 framebuffer clamp。
                float attenuation = _Intensity / distanceSq;

                // ------------------------------------------------------------
                // 5. 五种教学视图
                // ------------------------------------------------------------
                // 0：原始像素图。albedo 已乘 tint，输出管线会自动编码回 sRGB。
                if (_View == 0) return albedo;

                // 1：法线图显示。
                // 法线图是线性导入，encoded.rgb 是原始 0-1 值。
                // 如果直接输出，管线会做 LinearToSRGB 编码，显示会变亮。
                // 先用 SRGBToLinear 反向补偿，输出再编码，显示结果等于 PNG 原色。
                if (_View == 1) return half4(SRGBToLinear(encoded.rgb), albedo.a);

                // 2：点积受光强度。0 到 1 的灰度，alpha 沿用原图。
                // 教学视图会经过输出编码，显示亮度不是严格线性，但数值本身正确。
                if (_View == 2) return half4(diffuse.xxx, albedo.a);

                // 3：距离衰减预览。
                // attenuation 范围是 [0, ∞)，用 Reinhard 压缩到 [0,1)：
                // x / (1+x)，光源很近时也能看清明暗层次。
                if (_View == 3) return half4(attenuation.xxx / (1.0 + attenuation), albedo.a);

                // ------------------------------------------------------------
                // 6. 最终光照合成
                // ------------------------------------------------------------
                // 光照 = 环境光 + 光源色 × 点积 × 衰减
                float3 lighting = _Ambient.rgb
                                 + _LightColor.rgb * diffuse * attenuation;

                // 原色 × 光照。albedo 和 lighting 都在线性空间，
                // 输出到 sRGB framebuffer 时由管线自动编码。
                return half4(albedo.rgb * lighting, albedo.a);
            }
            ENDHLSL
        }
    }
}