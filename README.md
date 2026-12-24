# olp-kit — 旧笔记本 U 盘自动装机工具

一条命令，把普通 U 盘做成「十年旧笔记本自动装机盘」：插上 → 开机选 USB → 全自动装完 → 首次开机自动配好桌面、中文、梯子、PWA、Wine、安卓应用、办公套件和 DeepSeek Harness。

**离线优先架构**：Chrome / 代理客户端 / 安卓镜像 / WhiteSur 主题 / DeepSeek Harness 在**做盘时**预下载打进 U 盘——目标机器**没有网络也能装出全部组件**，梯子是可选能力而非装机前提（做盘时没抓全的资产才走"补装"兜底）。

**离线资产随仓库分发**：`assets.split/` 内含全部预取资产（379MB，切成 <90MB 分卷以符合 GitHub 单文件限制）。克隆仓库后 `build_iso.sh` 会自动调用 `scripts/unpack_assets.sh` 还原；也可直接 `bash scripts/fetch_assets.sh` 重新抓取最新版。当前清单：✅ Chrome 145M / ✅ DSH 全量前缀 193M / ✅ Node 24 / ✅ WhiteSur 主题×3 / ✅ Waydroid 客户端；⚠️ Clash Verge / v2rayA / 安卓镜像走首启在线兜底（GitHub 大文件或 OTA 动态分发，无法做盘时直链）。

面向 2013–2018 年的低配旧笔记本设计，目标是**批量修复这一大类机器**，也可发布到开源社区供更多人使用。

## 装完的系统有什么

| 能力 | 实现 |
| ---- | ---- |
| 轻量日常桌面 | Ubuntu 24.04 LTS + Xfce（支持到 2029 年） |
| **macOS 风格界面** | WhiteSur 主题全家桶（GTK/图标/光标/窗口按钮居左）+ Plank 底部 Dock + 顶栏，登录自动应用 |
| **macOS 手感输入** | 滚轮/触控板自然滚动 + 轻点即点按 + 三指手势（显示桌面/切工作区），`olp-input-mode mac\|win` 一键切回 Windows 手感 |
| 中文环境 | fcitx5 输入法 + Noto CJK 字体，开箱即用 |
| 挂梯子 | Clash Verge Rev（内存 ≤2GB 自动换 v2rayA），订阅一键导入 |
| **组件补装** | 配好梯子后一键补齐被网络推迟的组件（Chrome/代理/安卓镜像/DSH/主题） |
| PWA 应用 | Google Chrome（deb 非 snap）+ 配置清单自动生成桌面启动器 |
| **WebGPU/GPU 优化** | Vulkan ICD + VA-API 硬解自动铺装；Chrome 统一启动器全开 GPU 参数（WebGPU/光栅化/零拷贝/不解屏蔽老卡） |
| 轻度办公 | **Weave-Office**（Rust 全套：文档/表格/幻灯片/PDF/MD 单应用；LibreOffice 已按需求剔除，应急装回 `sudo apt install -y libreoffice`） |
| 独显兼容 | Intel/AMD 开箱即用；N 卡按代际自动装 470/550 驱动，失败自动回退 nouveau，绝不黑屏 |
| Wine | i386 多架构 + wine + winetricks + **DXVK / vkd3d 图形加速**（显卡有 Vulkan 就自动装，D3D→Vulkan 提升明显） |
| 安卓 App | Waydroid（无需 VT-x，老 CPU 可跑，含 ARM→x86 翻译） |
| DeepSeek Harness | 官方 npm CLI + `dsh web` 常驻 + Chrome 应用窗口（桌面体验） |
| F2FS | 闪存盘（SSD/eMMC）自动用 f2fs 根分区 + `noatime,discard`；机械盘用 ext4；`/boot` 固定 ext4 保开机 |

## 快速开始（macOS / Linux）

```bash
# 1. 准备依赖（macOS 用 Homebrew；Linux 装 xorriso mtools curl）
brew install xorriso mtools

# 2. （可选）复制配置模板并按需修改：订阅链接、PWA 清单、账号等
cp config.example.yaml config.yaml

# 3. 一条命令做出启动盘（需要输入目标 U 盘名二次确认）
./prepare_usb.sh
```

然后把 U 盘插进旧笔记本 → BIOS 设 USB 启动 → 不动它，倒计时自动装 → 首次进桌面自动完成全部配置。

## 目录结构

```
olp-kit/
├── prepare_usb.sh          # 主入口：自检 → 下载 ISO → 构建 → 写盘
├── config.example.yaml     # 用户配置模板
├── scripts/                # 下载 / 构建 / 写盘 / 环境自检
├── autoinstall/            # Ubuntu autoinstall 配置 + 首启配置模块
│   ├── user-data           # 无人值守安装主配置（模板，构建时注入）
│   ├── early/              # 安装器内早期脚本（磁盘探测、f2fs 决策）
│   └── seed/               # 打包进目标系统的首启脚本（模块化）
├── docs/                   # 使用指南 / 故障排查 / 硬件兼容矩阵
└── tests/qemu_smoke.sh     # 无真机时的 QEMU 全链路自检
```

## 安全须知

- 自动安装会**清空目标磁盘**：单盘机器静默执行，多块硬盘时会停下来让你亲手选盘；
- 写 U 盘前列出所有磁盘、需输入目标盘名二次确认，写完校验；
- 专有显卡驱动只在首次开机后安装，失败自动回退开源驱动，系统永远能开机。

## 文档

- [使用指南](docs/使用指南.md)（含常见品牌 BIOS 设置）
- [故障排查](docs/故障排查.md)
- [硬件兼容矩阵](docs/硬件兼容矩阵.md)

## 许可

MIT（见 [LICENSE](LICENSE)）。Ubuntu、各软件包版权归其各自所有者。
