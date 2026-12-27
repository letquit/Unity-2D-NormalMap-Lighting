using UnityEngine;
using UnityEngine.InputSystem;

// 脚本挂在相机上；RequireComponent 保证相机组件存在。
[RequireComponent(typeof(Camera))]
public sealed class LightingDemo : MonoBehaviour
{
    // 光源控制器。Inspector 里拖入场景中的 Point Light。
    [SerializeField] private PixelPointLight pointLight;

    // 是否自动环绕。
    [SerializeField] private bool orbit = true;

    // 自动环绕角速度，单位：度/秒。Min(0) 防止负数。
    [SerializeField, Min(0)] private float degreesPerSecond = 30f;

    // 椭圆轨道半径：x 方向 4.3，y 方向 3.55。
    [SerializeField] private Vector2 orbitRadius = new Vector2(4.3f, 3.55f);

    // 是否显示底部操作界面。H 键切换。
    [SerializeField] private bool showControls = true;

    // 五个视图的标签文字，顺序必须和 PixelPointLight.View 枚举一致。
    private static readonly string[] Views =
    {
        "1   原图", "2   法线", "3   点积", "4   衰减", "5   光照"
    };

    // 选中态金色，未选中态灰蓝色。
    private static readonly Color Gold  = new Color32(255, 211, 129, 255);
    private static readonly Color Muted = new Color32(151, 166, 194, 255);

    private Camera sceneCamera;   // 挂载的相机
    private GUIStyle label;       // OnGUI 用的文本样式
    private float angle;          // 当前环绕角度（弧度）
    private bool dragging;        // 是否正在拖动光源

    // UI 缩放：以 720 高、600 宽为基准，取较小比例，保证窄屏也能放下。
    private static float UiScale =>
        Mathf.Min(Screen.height / 720f, Screen.width / 600f);

    // 底部视图栏矩形。宽 530*scale，高 40*scale，
    // 水平居中，距离屏幕底部 104*scale。
    // 注意：OnGUI 坐标是左上原点，y 向下。
    private static Rect ViewBar => new Rect(
        (Screen.width - 530 * UiScale) / 2,
        Screen.height - 104 * UiScale,
        530 * UiScale,
        40 * UiScale);

    private void Start()
    {
        sceneCamera = GetComponent<Camera>();

        // 没有绑定光源就禁用脚本，避免后续空引用。
        if (!pointLight)
        {
            enabled = false;
            return;
        }

        // 让环绕角度对齐光源当前位置，恢复环绕时不会跳变。
        AlignOrbit();

        // 创建运行时动态字体，优先使用系统中文字体。
        label = new GUIStyle
        {
            alignment = TextAnchor.MiddleCenter,
            font = Font.CreateDynamicFontFromOSFont(new[]
            {
                "Microsoft YaHei UI", "Microsoft YaHei",
                "PingFang SC", "Noto Sans CJK SC",
                "Noto Sans SC", "SimHei"
            }, 18)
        };
    }

    // 根据光源当前位置，反推它在椭圆轨道上的参数角度。
    private void AlignOrbit()
    {
        Vector3 offset = pointLight.transform.position - pointLight.Center;

        // 把椭圆坐标归一化到单位圆：
        // x' = offset.x / radius.x，y' = offset.y / radius.y
        // 再 atan2(y', x') 得到角度参数。
        // max(radius, 0.01) 防止半径为 0 时除零。
        angle = Mathf.Atan2(
            offset.y / Mathf.Max(orbitRadius.y, 0.01f),
            offset.x / Mathf.Max(orbitRadius.x, 0.01f));
    }

    private void Update()
    {
        // 光源不存在或被禁用时不处理任何输入。
        if (!pointLight || !pointLight.isActiveAndEnabled) return;

        // ------------------------------------------------------------
        // 1. 键盘输入
        // ------------------------------------------------------------
        Keyboard keyboard = Keyboard.current;
        if (keyboard != null)
        {
            // Digit1..Digit5 在 Key 枚举中连续，
            // 所以 Digit1 + i 对应 1~5。
            for (int i = 0; i < Views.Length; i++)
                if (keyboard[Key.Digit1 + i].wasPressedThisFrame)
                    pointLight.Display = (PixelPointLight.View)i;

            // H 切换界面显示。
            if (keyboard.hKey.wasPressedThisFrame)
                showControls = !showControls;
        }

        // ------------------------------------------------------------
        // 2. 指针按下：先判断是否点在视图栏，否则开始拖动光源
        // ------------------------------------------------------------
        Pointer pointer = Pointer.current;
        Vector2 screen = pointer != null ? pointer.position.ReadValue() : Vector2.zero;

        if (pointer != null && pointer.press.wasPressedThisFrame)
        {
            // Input System 屏幕坐标：左下原点；
            // OnGUI 坐标：左上原点。这里翻转 y。
            Vector2 gui = new Vector2(screen.x, Screen.height - screen.y);

            if (showControls && ViewBar.Contains(gui))
            {
                // 点击视图栏：按 x 落在哪个 tab 计算索引。
                // Contains 保证 gui.x < bar.xMax，所以 index 不会等于 5。
                int index = Mathf.FloorToInt(
                    (gui.x - ViewBar.x) / ViewBar.width * Views.Length);
                pointLight.Display = (PixelPointLight.View)index;
            }
            else if (pointLight.UsesLight &&
                     sceneCamera.pixelRect.Contains(screen))
            {
                // 点击在相机画面内，且当前视图需要光照：
                // 开始拖动，并暂停自动环绕。
                dragging = true;
                orbit = false;
            }
        }

        // 松开指针、指针不存在，或当前视图不需要光照时，结束拖动。
        if (!pointLight.UsesLight || pointer == null || !pointer.press.isPressed)
            dragging = false;

        // 非光照视图不处理空格和移动。
        if (!pointLight.UsesLight) return;

        // ------------------------------------------------------------
        // 3. 空格暂停/恢复环绕
        // ------------------------------------------------------------
        if (keyboard != null && keyboard.spaceKey.wasPressedThisFrame)
        {
            orbit = !orbit;
            // 恢复环绕时重新对齐角度，避免从旧角度跳变。
            if (orbit) AlignOrbit();
        }

        // ------------------------------------------------------------
        // 4. 更新光源位置
        // ------------------------------------------------------------
        MoveLight(screen);
    }

    private void MoveLight(Vector2 screen)
    {
        Vector3 center = pointLight.Center;
        Vector3 position = pointLight.transform.position;

        if (dragging)
        {
            // 拖动：把屏幕坐标转成世界坐标，保持光源原来的 z 深度。
            // depth 是相机到光源平面的距离。
            // 2D 项目通常正交相机、朝 +Z，这样能保持世界 z。
            float depth = position.z - sceneCamera.transform.position.z;
            position = sceneCamera.ScreenToWorldPoint(
                new Vector3(screen.x, screen.y, depth));
        }
        else if (orbit)
        {
            // 自动环绕：角度按 degreesPerSecond 增加，
            // 位置沿椭圆轨道：
            // x = center.x + cos(angle) * radius.x
            // y = center.y + sin(angle) * radius.y
            angle += Time.deltaTime * degreesPerSecond * Mathf.Deg2Rad;
            position.x = center.x + Mathf.Cos(angle) * orbitRadius.x;
            position.y = center.y + Mathf.Sin(angle) * orbitRadius.y;
        }

        // 滚轮调高度。
        // scroll 向上为正；clamp 到 ±1 防止一帧跳太多。
        // height = center.z - position.z 是光源相对中心的高度值；
        // scroll 为正时 height 减小，position.z 向 center.z 靠近。
        float scroll = Mouse.current != null
            ? Mouse.current.scroll.ReadValue().y
            : 0f;

        if (scroll != 0f)
        {
            float height = Mathf.Clamp(
                center.z - position.z
                - Mathf.Clamp(scroll, -1f, 1f) * 0.25f,
                1.5f, 8f);
            position.z = center.z - height;
        }

        pointLight.transform.position = position;
    }

    private void OnGUI()
    {
        // 只在 Repaint 事件绘制，避免 Layout 事件重复画。
        // 没有 UI、没有光源或光源禁用时也不画。
        if (!showControls || !pointLight ||
            !pointLight.isActiveAndEnabled ||
            Event.current.type != EventType.Repaint) return;

        Rect bar = ViewBar;
        float scale = UiScale;
        float width = bar.width / Views.Length;

        // ------------------------------------------------------------
        // 1. 五个视图标签
        // ------------------------------------------------------------
        label.fontSize = Mathf.RoundToInt(17 * scale);

        for (int i = 0; i < Views.Length; i++)
        {
            Rect tab = new Rect(bar.x + i * width, bar.y, width, bar.height);
            bool selected = (int)pointLight.Display == i;

            // 选中金色；鼠标悬停白色；否则灰蓝。
            // Event.current.mousePosition 是 OnGUI 坐标（左上原点）。
            label.normal.textColor = selected
                ? Gold
                : tab.Contains(Event.current.mousePosition)
                    ? Color.white
                    : Muted;

            // 只绘制文字，不处理点击；点击判定在 Update 里。
            GUI.Label(tab, Views[i], label);

            // 底部指示线：选中金色，未选中深蓝灰。
            Color line = selected ? Gold : new Color32(52, 66, 91, 255);
            GUI.DrawTexture(
                new Rect(tab.x, tab.yMax, width,
                         Mathf.Max(1, Mathf.Round(2 * scale))),
                Texture2D.whiteTexture,
                ScaleMode.StretchToFill,
                true, 0, line, 0, 0);
        }

        // ------------------------------------------------------------
        // 2. 底部操作提示
        // ------------------------------------------------------------
        label.fontSize = Mathf.RoundToInt(14 * scale);
        label.normal.textColor = Muted;

        // 根据当前视图和是否环绕，选择提示文字。
        // switch 表达式：先匹配 Albedo/Normals，
        // 其余用 _ when orbit 区分环绕状态。
        string hint = pointLight.Display switch
        {
            PixelPointLight.View.Albedo =>
                "原图保留颜色和透明度     ·     按 3–5 查看受光效果",
            PixelPointLight.View.Normals =>
                "RGB 对应 XYZ     ·     N = normalize(RGB × 2 − 1)",
            _ when orbit =>
                "拖动光源     ·     滚轮调高度     ·     空格暂停环绕     ·     H 隐藏界面",
            _ =>
                "拖动光源     ·     滚轮调高度     ·     空格自动环绕     ·     H 隐藏界面"
        };

        GUI.Label(
            new Rect(bar.x, bar.yMax + 6 * scale, bar.width, bar.height),
            hint, label);
    }

    private void OnDestroy()
    {
        // 动态字体是运行时创建的，手动销毁避免泄漏。
        if (label != null && label.font) Destroy(label.font);
    }
}