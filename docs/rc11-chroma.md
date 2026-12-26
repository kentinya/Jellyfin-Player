# RC11 · 色度重建首轮验收

在 gpu-next 播放中，打开「播放设置 → 画质中心 → 色度重建」，可以比较双线性和 EWA Lanczos；Windows 另有 Mitchell、Spline36 和 Lanczos。它设置 mpv 的 cscale，不写画面放大 scale；默认还原恢复本次播放原设（含跟随放大），离开播放窗口不保存。[mpv 色度滤镜说明](https://mpv.io/manual/stable/#options-cscale)

用 4:2:0 片源，暂停在含原片内彩色文字、红蓝边缘或动画线条的一帧。保持画面放大算法不变，切双线性 → Mitchell → Spline36 → Lanczos → EWA Lanczos → 默认（还原）。I 面板应显示明确选中的色度算法；在跟随画面放大时以「色度重建」菜单的当前设置为准。切换不应重开或跳进度。4:4:4 一类无需补色的片源上可能没有差异，不能用播放器后来叠加的字幕做此测试。
