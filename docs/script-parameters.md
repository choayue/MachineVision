# 脚本视觉参数辅助

脚本编辑器中的 `roi`、`lineCaliper`、`circleCaliper` 会自动显示蓝色下划线。
点击函数名会打开参数辅助窗口，可在图像上拖动 ROI、直线端点或圆心/半径，也可以
直接修改右侧数值。

## 函数

```javascript
var box = roi(100, 80, 320, 240);

var line = lineCaliper(100, 200, 700, 300, 40);
// 返回 { type:"lineCaliper", x1,y1,x2,y2,width,length,angle,cx,cy }

var circle = circleCaliper(320, 240, 40, 120, 20);
// 返回 { type:"circleCaliper", cx,cy,innerRadius,outerRadius,width }
```

这些对象可以直接作为算法参数传入：

```javascript
createAlgorithm("直线查找", "lineFind", {
  caliper: lineCaliper(100, 200, 700, 300, 40),
  gradientThreshold: 20
});
var result = callProcess("直线查找", { image: img });
```

## findLine / findCircle

`findLine(...)` 和 `findCircle(...)` 是内置视觉工具，也会显示下划线。如果调用参数里包含
`lineCaliper(...)` / `circleCaliper(...)`，点击 `findLine` / `findCircle` 会直接打开
对应的卡尺辅助窗口并修改内嵌参数。它们会沿卡尺扫描灰度梯度并拟合直线/圆。

## 图像来源

辅助窗口支持：

- 选择本地图片；
- 如果脚本页/算法弹窗注入了相机管理器，可直接选择相机并点「拍照」；
- 没有图片时按 640×480 坐标拖动，适合先摆参数再换真实图像。

点击「应用」后，编辑器只替换被点击的函数调用文本，保留周围脚本不变。
