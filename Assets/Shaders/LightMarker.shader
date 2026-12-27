Shader "Pixel Lighting/Light Marker"
{
    Properties
    {
        // 光源颜色和透明度，由脚本在运行时写入。
        // alpha 同时控制整个标记的可见度，0 时完全不可见。
        [HideInInspector] _LightColor ("Light Color", Color) = (0, 0, 0, 0)
    }

    SubShader
    {
        // 在普通透明物体之后再画（Transparent+10），
        // 保证光源标记盖在精灵和光晕上面。
        Tags { "Queue"="Transparent+10" "RenderType"="Transparent" "RenderPipeline"="UniversalPipeline" }

        // 预乘 alpha 混合：
        // 输出 RGB 已经乘过 alpha，所以源用 One，
        // 目标用 OneMinusSrcAlpha 做遮挡。
        Blend One OneMinusSrcAlpha

        // 双面渲染，透明物体不写深度。
        Cull Off
        ZWrite Off

        Pass
        {
            // 让 URP 2D Renderer 在 2D 透明阶段绘制。
            Tags { "LightMode"="Universal2D" }

            HLSLPROGRAM
            #pragma vertex Vert
            #pragma fragment Frag

            // Core.hlsl 提供 TransformObjectToHClip 等基础工具。
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"

            // SRP Batcher 的 per-material 常量缓冲区。
            CBUFFER_START(UnityPerMaterial)
                half4 _LightColor;
            CBUFFER_END

            struct Varyings
            {
                float4 positionCS : SV_POSITION;   // 裁剪空间位置
                float2 uv : TEXCOORD0;             // 0~1 的 UV，对应标记四边形
            };

            Varyings Vert(float3 position : POSITION, float2 uv : TEXCOORD0)
            {
                Varyings output;
                output.positionCS = TransformObjectToHClip(position);
                output.uv = uv;
                return output;
            }

            half4 Frag(Varyings input) : SV_Target
            {
                // ------------------------------------------------------------
                // 1. 坐标：以四边形中心为原点，缩放到“像素网格”
                // ------------------------------------------------------------
                // uv 从 [0,1] 变到 [-32.5, 32.5]，共 65 个像素单位。
                // 这对应 65×65 的像素画布，中心在 (0,0)。
                float2 p = (input.uv - 0.5) * 65.0;

                // 把坐标吸附到最近的整数格，并取绝对值。
                // 这样 ray / disk 的判定基于对称的整数像素格，
                // 形成像素艺术式的硬边形状。
                float2 cell = abs(round(p));

                // 到中心的距离平方，用于光晕衰减。
                float radiusSq = dot(p, p);

                // ------------------------------------------------------------
                // 2. 两层指数衰减光晕
                // ------------------------------------------------------------
                // exp2(-x) = 2^(-x)。两项叠加：
                // - 第一项 0.32 * 2^(-r²*0.027)：衰减快，形成内层亮晕；
                // - 第二项 0.075 * 2^(-r²*0.007)：衰减慢，形成外层柔晕。
                // 系数都是经验值，用来调出“像素游戏里的柔光”观感。
                float glow = 0.32 * exp2(-radiusSq * 0.027)
                           + 0.075 * exp2(-radiusSq * 0.007);

                // ------------------------------------------------------------
                // 3. 中心亮盘
                // ------------------------------------------------------------
                // step(edge, x) = x >= edge ? 1 : 0。
                // 这里 dot(cell,cell) <= 10 时为 1，
                // 即半径 √10 ≈ 3.16 像素的实心圆盘。
                float disk = step(dot(cell, cell), 10.0);

                // ------------------------------------------------------------
                // 4. 十字/对角光芒
                // ------------------------------------------------------------
                // 两条规则：
                // a) 水平或垂直方向，长度 5~7 的射线：
                //    min(cell.x, cell.y) == 0 表示在坐标轴上，
                //    max(cell.x, cell.y) 在 [5,7] 之间是射线长度。
                // b) 对角线方向，长度 4：
                //    cell.x == cell.y && cell.x == 4。
                // cell 是 round 后的整数，所以 == 比较是安全的。
                float ray = (min(cell.x, cell.y) == 0
                             && max(cell.x, cell.y) >= 5
                             && max(cell.x, cell.y) <= 7)
                          || (cell.x == cell.y && cell.x == 4);

                // ------------------------------------------------------------
                // 5. 颜色分层
                // ------------------------------------------------------------
                // 基础色：光源色偏暖（乘 1, 0.68, 0.4 得到橙黄色）。
                // ray 区域用纯光源色，比外围暖色更亮。
                float3 color = lerp(_LightColor.rgb * float3(1, 0.68, 0.4),
                                    _LightColor.rgb,
                                    ray);

                // disk 区域：光源色与白色 0.65 混合，形成更亮的核心。
                color = lerp(color,
                             lerp(_LightColor.rgb, 1.0, 0.65),
                             disk);

                // ------------------------------------------------------------
                // 6. 不透明度
                // ------------------------------------------------------------
                // 取 glow / disk / ray 的最大值：
                // - 光晕区域由 glow 决定，柔和衰减；
                // - 圆盘和射线区域是硬边，opacity = 1 * _LightColor.a。
                // 最后乘 _LightColor.a，脚本可以整体淡入淡出。
                float opacity = max(glow, max(disk, ray)) * _LightColor.a;

                // ------------------------------------------------------------
                // 7. 预乘 alpha 输出
                // ------------------------------------------------------------
                // Blend 是 One OneMinusSrcAlpha，所以 RGB 必须预乘 alpha。
                // 返回 (color * opacity, opacity) 与混合状态匹配。
                return half4(color * opacity, opacity);
            }
            ENDHLSL
        }
    }
}