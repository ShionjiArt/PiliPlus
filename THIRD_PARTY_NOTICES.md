# 第三方声明

本维护版的部分功能和数据来自下面的项目，在此致谢并附上许可。原版 PiliPlus 自带的第三方库见 [README](README.md) 和 `pubspec.yaml`。

## ccb（Custom CDN of Bilibili）

- 项目：<https://github.com/Kanda-Akihito-Kun/ccb>（作者 Kanda-Akihito-Kun）
- 用到的部分：视频 CDN 节点表。`assets/cdn_nodes.json` 是该项目 `data/cdn.json` 在提交 [`704d278`](https://github.com/Kanda-Akihito-Kun/ccb/blob/704d278172743b78d527c84419e18b80496a1c90/data/cdn.json)（2026-11-22）时的原样副本；App 里的「更新列表」从该项目 `main` 分支下载同一个文件。
- 许可：MIT，全文如下。

```text
MIT License

Copyright (c) 2025 鼠鼠今天吃嘉然

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## PiliNara

- 项目：<https://github.com/Starfallan/PiliNara>（作者 Starfallan）
- 用到的部分：视频 CDN 节点选择与测速，来自提交 `278d05f81`、`8e0a15460`、`929a49def`、`249eafd80`、`5b3729e37`，由 shiyu-zzy 移植到本仓库（[#74](https://github.com/ShionjiArt/PiliPlus/pull/74)）。
- 许可：GPL-3.0，与本仓库相同，见 [LICENSE](LICENSE)。
