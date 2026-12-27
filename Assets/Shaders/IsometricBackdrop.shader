Shader "Pixel Lighting/Isometric Backdrop"
{
    SubShader
    {
        // 背景队列，最先绘制；不透明，但 2D 场景里不需要写深度。
        Tags { "Queue"="Background" "RenderType"="Opaque" "RenderPipeline"="UniversalPipeline" }

        // 双面渲染；透明/背景物体不写深度。
        Cull Off
        ZWrite Off

        Pass
        {
            // 让 URP 2D Renderer 绘制这个 Pass。
            Tags { "LightMode"="Universal2D" }

            HLSLPROGRAM
            #pragma vertex Vert
            #pragma fragment Frag

            // Core.hlsl 提供 TransformObjectToHClip / TransformObjectToWorld。
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
            // Color.hlsl 提供 SRGBToLinear。
            #include "Packages/com.unity.render-pipelines.core/ShaderLibrary/Color.hlsl"

            struct Varyings
            {
                float4 positionCS : SV_POSITION;   // 裁剪空间位置
                float2 position : TEXCOORD0;       // 世界空间 xy，用来驱动程序化图案
            };

            Varyings Vert(float3 position : POSITION)
            {
                Varyings output;

                // 对象空间 → 裁剪空间。
                output.positionCS = TransformObjectToHClip(position);

                // 对象空间 → 世界空间，只取 xy。
                // 背景图案固定在世界空间，不随四边形 UV 变形。
                output.position = TransformObjectToWorld(position).xy;

                return output;
            }

            half4 Frag(Varyings input) : SV_Target
            {
                // p 是世界空间 xy。背景是程序化的，不需要纹理 UV。
                float2 p = input.position;

                // ------------------------------------------------------------
                // 1. 中心光池：深色背景 → 中心亮蓝灰
                // ------------------------------------------------------------
                // exp2(-dot(p,p)*0.046)：
                // 中心 p=0 时为 1，向外指数衰减到 0。
                // 半衰半径约 sqrt(1/0.046) ≈ 4.66 世界单位。
                float pool = exp2(-dot(p, p) * 0.046);

                // 颜色从深蓝灰 lerp 到亮蓝灰。
                // 这些常量按 sRGB 显示色设计，最后统一转线性。
                float3 color = lerp(
                    float3(0.046, 0.059, 0.106),
                    float3(0.183, 0.231, 0.344),
                    pool
                );

                // ------------------------------------------------------------
                // 2. 等距网格：两组 2:1 斜线
                // ------------------------------------------------------------
                // 把网格原点移到打印机底边附近：
                // floorPos = 0 对应 p = (0.05, -1.55)。
                float2 floorPos = p + float2(-0.05, 1.55);

                // 两组线：
                //   grid.x = (y + 0.5x) / 0.8
                //   grid.y = (y - 0.5x) / 0.8
                // 等值线是 y ± 0.5x = 0.8k，斜率 ∓0.5，
                // 即 2:1 等距网格；线间距沿 y 为 0.8，沿 x 为 1.6。
                float2 grid = (floorPos.y + float2(0.5, -0.5) * floorPos.x) / 0.8;

                // 到最近整数网格线的周期距离：
                // frac(grid+0.5)-0.5 得到 [-0.5,0.5]，
                // abs 后得到 [0,0.5] 的“到线距离”。
                // 除以 fwidth(grid) 把距离换算成屏幕像素尺度，
                // 这样线宽不随相机缩放变化。
                float2 edge = abs(frac(grid + 0.5) - 0.5) / fwidth(grid);

                // 取两组线中更近的一条。
                // 距离 0 是线中心，约 1 像素处为线边缘。
                // 1 - smoothstep(...) 让线中心亮、边缘平滑消失。
                float gridLine = 1.0
                    - smoothstep(0.05, 0.95, min(edge.x, edge.y));

                // 网格的椭圆衰减：
                // x 系数 0.03 小 → 横向宽；
                // y 系数 0.24 大 → 纵向窄。
                // 中心为 1，远处为 0，让网格只在中心附近可见。
                float fade = exp2(
                    -0.03 * floorPos.x * floorPos.x
                    -0.24 * floorPos.y * floorPos.y
                );

                // 把蓝灰网格线加到背景色上。
                // 这里在 sRGB 显示空间做加法，属于美术调色；
                // 最后统一转线性输出。
                color += float3(0.10, 0.14, 0.20) * gridLine * fade;

                // ------------------------------------------------------------
                // 3. 中心菱形暗区 / 接触阴影
                // ------------------------------------------------------------
                // footprint = |x|/2 + |y| 是加权曼哈顿距离，
                // 等值线是菱形，斜率 ±0.5，与等距网格方向一致。
                // 中心 footprint=0，沿 y 到 1.42~1.92，沿 x 到 2.84~3.84。
                float footprint = abs(floorPos.x) * 0.5 + abs(floorPos.y);

                // footprint 小于 1.42 时乘 0.36（中心变暗），
                // 大于 1.92 时乘 1.0（外围恢复），中间平滑过渡。
                // 这模拟打印机底部的接触阴影/地面暗区。
                color *= lerp(
                    0.36,
                    1.0,
                    smoothstep(1.42, 1.92, footprint)
                );

                // ------------------------------------------------------------
                // 4. 输出
                // ------------------------------------------------------------
                // color 是按 sRGB 显示色设计的；
                // 线性渲染管线需要先转线性，输出时管线再编码回 sRGB。
                // alpha=1，背景完全不透明。
                return half4(SRGBToLinear(color), 1);
            }
            ENDHLSL
        }
    }
}