# Enzo 的打工表 · Kindle PW3

一块在 Kindle Paperwhite 3（第七代，1072 × 1448）上本机运行的墨水屏看板。包含日／周／月飞书 CalDAV 日历、Open-Meteo 天气、飞书企业邮箱只读列表与正文，以及 30 张作品组成的息屏画廊。电脑关机后，Kindle 连 Wi‑Fi 仍可自行请求日历、天气和邮件。

![画廊总览](gallery/gallery-contact-30.jpg)

## 状态与边界

这份代码来自一台已越狱的 PW3，固件 5.16.2.1.1。该设备已实机验证日历、天气、邮件，以及书库、阅读和看板内的画作锁屏。它是设备定制项目，不是通用 Kindle 安装包。日历与邮件均为只读；同步需要 Wi‑Fi，离线时日历使用本机缓存。天气当前写死为上海，可在 `standalone/weather.lua` 中调整坐标和时区。

仓库没有任何账号密码、邮件、日程缓存、设备日志或 Kindle 私有配置。请勿把自己的 `private/`、`cache/`、`mail-auth.conf`、日志或设备备份提交到 Git。

## 结构

- `standalone/`：Lua 应用、CalDAV/IMAP/天气读取、灰阶界面、触控和帧绘制源码。
- `standalone/assets/`：界面模板和天气图标。
- `gallery/screensavers/`：30 张 1072 × 1448、PNG8 索引色的系统屏保图。
- `gallery/sources.json`：新增 27 张公有领域画作的来源；最初 3 张莫奈作品来源见下方。

## 移植提示

设备需要已配置的越狱环境、Lua、curl、FBInk、触控读取程序，以及 [NiLuJe 的 ScreenSavers Hack](https://www.mobileread.com/forums/showthread.php?t=195474)。该 Hack 的安装方法以作者文档为准。`standalone/render_frame.c` 依赖 `vendor/stb_truetype.h`；字体和 ARM 可执行文件需自行构建并放入 `standalone/`。`make_templates.py` 需要 Pillow，可重新生成模板。

在 Kindle 上创建 `standalone/private/config.lua`，参考 `standalone/config.example.lua`。CalDAV 与邮箱专用密码分别放在设备私有的 curl 配置文件中，切勿放入源码。画廊的 PNG 用于系统屏保；若想在打工表内也显示画作，可将 PNG 转为同尺寸的 8 位 PGM，命名为 `standalone/gallery/gallery-01.pgm` 至 `gallery-30.pgm`。当前运行脚本的绝对路径是 `/mnt/us/kindle-calendar/`，移植时需对应调整。

## 画作与文字

最初 3 张莫奈画作来自芝加哥艺术博物馆的公有领域图像：[Water Lilies](https://www.artic.edu/artworks/16568/water-lilies)、[Water Lily Pond](https://www.artic.edu/artworks/87088/water-lily-pond)、[Cliff Walk at Pourville](https://www.artic.edu/artworks/14620/cliff-walk-at-pourville)。其余作品的 Wikimedia Commons 文件页收录在 `gallery/sources.json`。30 张屏保图不适用本仓库的代码许可证；请按各作品来源页面核对再分发。画面中的三句电影台词也不适用代码许可证。

## 许可证

本项目原创程序代码以 MIT 许可证发布，见 `LICENSE`。`standalone/vendor/stb_truetype.h` 保留其原有许可声明。画作、电影台词与外部字体各按其来源授权。
