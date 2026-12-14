# RC14 · 高级播放功能

## 章节

在原画直放的影片中打开「播放设置 → 章节」，点章节即可跳转到开头。章节来自[当前片源的 mpv 时间轴](https://mpv.io/manual/stable/#command-interface-chapter-list)；无标题时显示章号，无可读章节时显示说明。切片源后不沿用旧章节。转码或带时间偏移的流暂不显示这一入口，不拿另一版本的时间猜测。章节与跳片头片尾所用的媒体片段是独立数据。

## 片头片尾

只在播放进入 Jellyfin [媒体片段](https://jellyfin.org/docs/general/server/metadata/media-segments/) 标记的 Intro 或 Outro 时间段时显示按钮，点按才跳到段落结束。没有标记或服务器不支持时不显示，不从章节推测。第一版仅在可确认是该条目单一原版、无偏移且未走服务器转码时启用，防止不同版本的时间戳串用。
