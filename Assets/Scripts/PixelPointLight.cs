using UnityEngine;

// ExecuteAlways：编辑模式下也运行 LateUpdate，能在 Scene 视图里实时预览。
// DisallowMultipleComponent：同一 GameObject 只能挂一个光源控制器。
[ExecuteAlways]
[DisallowMultipleComponent]
public sealed class PixelPointLight : MonoBehaviour
{
    // 五种教学视图，顺序必须和 LightingDemo.Views 数组一致。
    public enum View
    {
        Albedo,       // 0 原图
        Normals,      // 1 法线
        Diffuse,      // 2 点积
        Attenuation,  // 3 衰减
        Lit           // 4 最终光照
    }

    // 被照亮的精灵。Inspector 里拖入 SpriteRenderer。
    [SerializeField] private SpriteRenderer target;

    // 当前视图。LightingDemo 通过 Display 属性读写。
    [SerializeField] private View view = View.Lit;

    // 光源颜色。ColorUsage(false) 表示不显示 HDR 颜色选择器。
    [SerializeField, ColorUsage(false)]
    private Color lightColor = new Color32(255, 225, 179, 255);

    // 光源强度：距光源 1 个世界单位处的光照值。
    // Min(0) 禁止负数。
    [SerializeField, Min(0), Tooltip("距光源 1 个世界单位处的光照强度")]
    private float intensity = 23f;

    // 环境光：背光面的基础亮度。
    // 设为黑色可单独观察点光源，不想要环境光时用。
    [SerializeField, ColorUsage(false), Tooltip("背光面的环境光。设为黑色可单独观察点光源。")]
    private Color ambient = new Color32(75, 91, 135, 255);

    // 对外暴露的视图属性。
    public View Display { get => view; set => view = value; }

    // 点积、衰减、光照视图需要光源参与；
    // 原图、法线视图不需要，LightingDemo 用这个判断是否允许拖动光源。
    public bool UsesLight => view >= View.Diffuse;

    // 光源环绕中心：精灵包围盒中心。
    // target 为空时返回原点，避免空引用。
    public Vector3 Center => target ? target.bounds.center : Vector3.zero;

    // Shader 属性 ID，静态缓存避免每帧字符串查找。
    private static readonly int LightPosition = Shader.PropertyToID("_LightPosition");
    private static readonly int PixelSize     = Shader.PropertyToID("_PixelSize");
    private static readonly int LightColor    = Shader.PropertyToID("_LightColor");
    private static readonly int Intensity     = Shader.PropertyToID("_Intensity");
    private static readonly int Ambient       = Shader.PropertyToID("_Ambient");
    private static readonly int DisplayView   = Shader.PropertyToID("_View");

    // 复用的 MaterialPropertyBlock，避免每帧 new。
    private MaterialPropertyBlock properties;

    // 光源标记的 Renderer（可选）。同一个 GameObject 上的 Marker 子物体。
    private Renderer marker;

    private void OnEnable()
    {
        properties = new MaterialPropertyBlock();
        TryGetComponent(out marker);

        // 立即更新一次，保证启用瞬间参数就正确。
        LateUpdate();
    }

    private void LateUpdate()
    {
        // 没有目标或目标没有精灵时不更新。
        if (!target || !target.sprite) return;

        // ------------------------------------------------------------
        // 1. 把光源世界位置换算成精灵像素坐标
        // ------------------------------------------------------------
        // 光源和像素都用原图左下角作原点，+Z 表示朝向相机。
        Sprite sprite = target.sprite;

        // InverseTransformPoint：世界位置 → target 的局部空间。
        // 再乘 pixelsPerUnit：世界单位 → 像素单位。
        Vector3 position =
            target.transform.InverseTransformPoint(transform.position)
            * sprite.pixelsPerUnit;

        // origin = 精灵左下角在纹理中的像素坐标。
        // sprite.rect.position 是精灵在图集纹理中的左下角；
        // sprite.pivot 是轴心在精灵矩形内的像素偏移。
        // 二者相加 = 精灵左下角在纹理中的位置。
        Vector2 origin = sprite.rect.position + sprite.pivot;

        // 局部像素坐标加上 origin，得到纹理像素坐标。
        // flipX/flipY 时精灵被镜像，光源的局部坐标也要取反，
        // 否则光源相对精灵的位置会反。
        position.x = origin.x + (target.flipX ? -position.x : position.x);
        position.y = origin.y + (target.flipY ? -position.y : position.y);

        // 2D 相机默认在 z 负方向朝 +Z 看。
        // 世界 z 越大越远离相机。Shader 里希望 z 越大越靠近相机（朝向观察者），
        // 所以取反。
        position.z = -position.z;

        // ------------------------------------------------------------
        // 2. 写主光照 Shader 的参数
        // ------------------------------------------------------------
        // 先读取当前 block，再修改，再写回。
        // 这样不会丢失其他脚本设置的参数，也不会实例化材质。
        target.GetPropertyBlock(properties);

        // 光源位置：像素坐标，xyz 分别对应图像 x、y 和高度 z。
        properties.SetVector(LightPosition, position);

        // 每个像素对应多少世界单位。
        // lossyScale 是世界缩放；除以 pixelsPerUnit 得到“每像素世界单位”。
        // Shader 里用它把像素距离转成世界距离。
        properties.SetVector(
            PixelSize,
            target.transform.lossyScale / sprite.pixelsPerUnit);

        properties.SetColor(LightColor, lightColor);
        properties.SetFloat(Intensity, intensity);
        properties.SetColor(Ambient, ambient);
        properties.SetFloat(DisplayView, (float)view);

        target.SetPropertyBlock(properties);

        // ------------------------------------------------------------
        // 3. 更新光源标记颜色
        // ------------------------------------------------------------
        if (marker)
        {
            // 重新读取 marker 的 block，因为上面复用了同一个 properties 对象。
            marker.GetPropertyBlock(properties);

            // 只有需要光照且强度大于 0 时才显示标记；
            // 否则设成透明，标记不可见。
            properties.SetColor(
                LightColor,
                UsesLight && intensity > 0 ? lightColor : Color.clear);

            marker.SetPropertyBlock(properties);
        }
    }

    private void OnDisable()
    {
        // 禁用时清除 property block，避免残留参数影响其他实例。
        if (target) target.SetPropertyBlock(null);
        if (marker) marker.SetPropertyBlock(null);
    }
}