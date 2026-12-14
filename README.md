# 小米平板 5 Pro（elish，SM8250）Windows 11 ARM64 移植

中文 | [English](README.en.md)

这个仓库收录移植过程中**我们自己写的源码**：UEFI 上的改动、电源驱动（PEP）、Adreno 650 显卡驱动（内核态加用户态）、触控、蓝牙和亮度驱动，以及刷机、安装和调试脚本。还附带整个系统的问题清单。

> 用法：安卓照常开机；电脑用 `fastboot boot` 临时启动 UEFI，再进 Windows。**全程不刷 boot 等分区。**
> 只装 Windows 时要改一次分区表，把 userdata 切出 esp 和 win 两个分区。

问题清单（已修好的和没解决的）见 [BUGS.md](BUGS.md)。

## 2026-12-13 更新：Windows 11 26300 + lgs3137 的 UEFI

现在的组合是：Windows 11 26300.9457，用 [lgs3137/windows_oem_xiaomi_elish](https://github.com/lgs3137/windows_oem_xiaomi_elish) 的 UEFI 和驱动仓库，再加上我们的 GPU 栈。

在这个组合上，桌面由我们的驱动显示、用 GPU 渲染。刷新率设为 120Hz，有画面变化时 DWM 能跑到 100–120 fps。

为此修了下面几个问题：

| 问题 | 原因 | 修复 |
|---|---|---|
| GPU 接管显示后 DWM 反复崩溃（`0xc00000fd`） | 26100 起，DWM 线程的栈变小了，而用户态驱动里有 4 个函数一进来就在栈上要 70–107 KB：<br>• `zink_create_vertex_state`（整个 `zink_context`）<br>• `Shader_tgsi_translate_ex`（`Shader_xlate`）<br>• `zink_descriptor_program_init`（bindings / entries 数组）<br>• turnip 的 `try_move_postdominator`（`loads[]`），会被内联进 `nir_opt_varyings` | 这几块都改成在堆上分配，函数主体不变（见 `gpu-mesa/`）。现在最大的栈帧约 15 KB |
| GPU 显示时有两个显示器 | `ROOT\BasicDisplay` 也在显示 | `elish-gpu.ps1 display-on` 同时把 BasicDisplay 的 Start 设为 4 |
| 桌面卡、帧率乱跳 | 朋友的 UEFI 把 CPU 大核留在最低频（gold 710 / prime 844 MHz），内存带宽也没有投票 | 用 `elish-clk/`（elishclk.sys）：<br>• 从显示 RSC 给 DDR 投票（DdrVote 2 = 最高档）<br>• 把 EPSS 调到最高档（ClkCpu 1，prime 3187 MHz） |
| 帧率封顶在约 60 | 每次 present 都要等 GPU 把整帧画完再翻页，CPU 和 GPU 串行 | F1 异步翻页（`DxgiFns.cpp`）：<br>• fence 交给后台线程，由它等 GPU 完成后再翻页<br>• 下一帧开始前先确认上一帧的翻页已经生效 |

一键刷机脚本在 `flashpack-26300/`（电脑端运行，需要平板安卓已 root）：
- 检查 Win11 ARM64 镜像，以及安卓的 `/dev/block/by-name/win`、`esp`；
- 平板切成 USB 大容量存储，DISM 写入 Win11，注入驱动，bcdboot 写启动文件；
- 首次登录时，install-all 装完驱动后运行 `elish-post.ps1`，打开 elishclk、GPU 显示 120Hz，并放好横屏工具。

打包用的驱动二进制、固件和 lgs3137 的仓库**不在这里**：打包时把 `elish-post.ps1` 放进他仓库的 `Install\`，并在 `install-all.ps1` 末尾调用它。

## 各部分现状（2026-12-13）

现在作者平板上的组合是：**Windows 11 Pro 26300.9457 + [lgs3137/windows_oem_xiaomi_elish](https://github.com/lgs3137/windows_oem_xiaomi_elish) 的 UEFI 和驱动仓库 + 我们的 GPU 栈**。这套组合下 Wi-Fi、蓝牙、音频、传感器等都工作正常。

### 硬件适配（引自 lgs3137 的仓库）

下表引自 lgs3137 仓库的 README（提交 f3f69b6）。这些驱动、固件和源码都在**他的仓库**里，不在本仓库。只有最后两行 GPU 改成了我们这次的结果。

| 硬件模块 | 状态 | 驱动 / 组件 | 方案 |
|---|---|---|---|
| 平台电源管理（PEP） | ✅ | `01_elish-pep`（`ACPI\QCOM2519`） | QualcommPEP SM8250 预编译包 |
| 蓝牙 | ✅ | `02_elish-pwr` + `htbtfw20.tlv` | 接管 QUP0 SE6 GENI UART，挂载 `BthMini` 总线 |
| Wi-Fi（5 GHz / 2.4 GHz） | ✅ | `02_elish-pwr` + `03_WLAN_QCA6390` | 配置供电和 PCIe0 SMMU；内置专属 `bdwlan.elf` |
| 双电芯电量计与快充 | ✅ | `04_elish-batt` | SPMI 读取 PM8150B；15–18 W SMB5 PPS 快充和温控降流 |
| 背光与电源键锁屏 | ✅ | `05_elish-backlight` | QUP I2C 控制 KTZ8866；电源键息屏和 `Win+L` 锁屏 |
| 触控（250 Hz） | ✅ | `06_elish-touch` | QUP0 SE4 GENI SPI 读取 NT36523，上报 HID，带看门狗 |
| 官方磁吸键盘 | ✅ | `07_elish-keyboard` | LPASS LPI GPIO 9 上拉，持续轮询加 KeepAlive 握手 |
| 8 扬声器与内置麦克风 | ✅ | `08_elish-audio` | ADSP PAS 启动 + MI2S2 + 8× CS35L41 + WCD9380 |
| 加速度 / 陀螺仪 / 磁力计 / 光感 | ✅ | `09_elish-sensors` | SLPI PAS + FastRPC + QMI SSC，接入 Windows HID Sensor |
| 北斗 / GPS | ✅ | `10_elish-gps` | QUP0 SE5 GENI UART → `COMx`（默认关闭） |
| USB-C 自动 5V OTG 供电 | ✅ | `11_elish-otg` | 轮询 PM8150B Type-C 状态，自动控制 OTG |
| 闪光灯 / 手电筒 | ✅ | `12_elish-torch` | SPMI 控制 PM8150L Flash LED |
| USB 外设与网络共享 | ✅ | `13_elish-usb-inbox` | 系统自带 INF 绑定 Hub、U 盘、HID、RNDIS / NCM |
| 设备管理器无感叹号 | ✅ | `14_elish-null` | 空驱动匹配 45 个未使用的 ACPI ID |
| PM8150 硬件 RTC 校时 | ✅ | `15_elish-rtc` | 开机读取 PM8150 RTC，自动校准时间 |
| Adreno 650 上电验证 | ✅ | `16_elish-gpu` | 独立上电、GMU 时钟、SMMU 和 zap 鉴权验证 |
| **Adreno 650 WDDM 2.0（显示 + 渲染）** | ✅ **本仓库** | `17_elish-rgpu`（`gpu-kmd/`、`gpu-mesa/`） | lgs3137 的表里这一项还是「调试中，待修复 UMD 栈溢出」。我们修好了栈溢出，现在 GPU 接管显示（120 Hz），DWM 用 GPU 渲染。详见上一节 |
| 侧边指纹（Goodix GF3626） | ⏸ 暂缓 | — | 依赖 TrustZone QSEECom 和闭源 TA，还需要 Windows Hello 适配器 |
| 前后摄像头 | ❌ | — | Windows ARM64 上缺 SM8250 CamSS / ISP 驱动框架 |

各模块的已知限制和注意事项，见 lgs3137 仓库的 [Platform/Drivers/README.md](https://github.com/lgs3137/windows_oem_xiaomi_elish/blob/main/Platform/Drivers/README.md)。

### 本仓库负责的部分

| 部分 | 状态 | 源码 |
|---|---|---|
| GPU 显示 | ✅ 我们的 KMD 接管屏幕，120 Hz，BasicDisplay 关闭。有画面变化时 DWM 能跑到 100–120 fps | `gpu-kmd/`、`gpu-mesa/` |
| GPU 渲染 | ✅ DWM 和 x64 / ARM64 程序的 D3D10 / D3D11 都走 Adreno 650。Vulkan（turnip）可用；D3D12 用应用目录里的 vkd3d-proton。任务管理器能看到 GPU | `gpu-kmd/`、`gpu-mesa/` |
| CPU / 内存频率 | ✅ elishclk 把 CPU 拉到最高档（prime 3187 MHz），DDR 投最高档。lgs3137 的 UEFI 默认把大核留在最低频，所以要用 GPU 显示必须装这一项 | `elish-clk/` |
| 一键刷机 | ✅ `flashpack-26300`：在电脑端运行，需要安卓已 root，平板会切成 U 盘模式。作者平板上分段验证过，「只检查不写入」也跑通了；完整的一次性流程还没在其他平板上跑过 | `flashpack-26300/` |
| 启动 | ✅ 电脑用 `fastboot boot` 临时启动 UEFI，不刷任何启动分区。Windows 重启后平板会回到安卓，要再 `fastboot boot` 一次 | `flashpack-26300/boot.ps1` |
| 屏幕方向 | ✅ 横屏正常（实机确认）。「设置」里没有方向选项，用 `C:\elish\rot\` 的工具切换（横屏 / 横屏反向 / 竖屏）。切换不保存，重启后回到竖屏 | `flashpack-26300/rot/` |

### 更早的方案（22621 + 我们自己的 UEFI）

2026-12-12 之前，作者用的是 Windows 11 22621，加上我们自己的一整套：
- 基于 Renegade edk2-msm 的 UEFI（`uefi/`）；
- 自写 SM8250 PEP（`pep/`）；
- 触控（`touch/`）、蓝牙（`elishbt`，`bluetooth/`）和亮度（`elishbl`，`backlight/`）驱动。

这些源码继续保留在本仓库。当时的问题和结论见 [BUGS.md](BUGS.md)。

## GPU 软件栈

```
应用 / DWM ──D3D10/11──> elishumd.dll（ARM64X 转发：_arm64 原生 / _x64 给模拟运行的 x64 程序）
                           = Mesa d3d10umd + zink
                              └─Vulkan─> turnip（Mesa freedreno），新增 WDDM 后端 tu_knl_wddm.cc
                                          └─D3DKMT─> elishrgpu.sys（自己写的 WDDM 2.0 内核驱动：显示 + 渲染）
                                                       └─> Adreno 650（由 PEP 上电并启动 GMU、加载 SQE / zap）
```

- DXVK、vkd3d-proton 是放在应用目录里用的，不走系统自动路径。
- 系统还没有 D3D9 / D3D12 用户态驱动，也不支持 32 位程序，详见 BUGS.md。

## 目录

| 目录 | 内容 |
|---|---|
| `uefi/edk2-msm/` | 我们在 edk2-msm 源码树里加的文件，全部以 `Elish*` 开头：<br>• `ElishUsbImages.h`：fastboot 扩展命令，如 boot-esp / stage / ramdisk / get_staged / sosi / arg<br>• `ElishPcie.h`：PCIe0 和 SMMU 初始化<br>• `ElishBtUart.h`、`ElishNt36Spi.h`、`ElishPmic.h` 等探测代码<br>• 另有 `elish.dsc` / `elish.fdf.inc` |
| `uefi/gpuv13/` | gpuv13 的 `ElishUsbImages.h` 和生成它的脚本：自己解析 SMEM，填入 SOSI，并加了 pick / put-pe / boot-pe |
| `pep/` | 自己写的 PEP `qcpep8250.sys`（KMDF），绑定 `ACPI\QCOM2519`，包含 GMU 启动、HFI、CP 启动、GPU SMMU |
| `gpu-kmd/` | WDDM 内核驱动 `elishrgpu.sys` 的完整源码（显示、渲染、GMU / CP / SMMU 启动）和 INF。固件从 `System32\drivers\elish-gpu\` 读取 |
| `gpu-mesa/` | 改过的 Mesa 26.2.7 文件（MIT，路径和上游一致）、ARM64X 转发 DLL、编译配置 |
| `gpu-flash-package/` | 单独的 GPU 驱动刷入包（用朋友的 UEFI），说明见该目录 |
| `flashpack-26300/` | 26300 一键刷机脚本（电脑端 + 已 root 的安卓 + U 盘模式）、`elish-post.ps1`、横屏工具 `rot/` |
| `elish-clk/` | `elishclk.sys`：DDR 投票（显示 RSC 的 TCS）和 CPU EPSS 调频 |
| `touch/` | NT36523 触控驱动，基于 MIT 许可的开源触控驱动修改 |
| `bluetooth/` | `elishbt.sys`：QCA6390 的 UART HCI 传输驱动 |
| `backlight/` | `elishbl.sys` 和 `brightness.c`（亮度滑块） |
| `tools/winpe/` | 生成 WinPE 内存盘（GPT + FAT），以及离线修改 BCD 和注册表的脚本 |
| `tools/dualboot/` | 分区切分 `gptsplit`、一键安装包、WinPE 任务（agent / jobs）、触控 / 蓝牙 / Wi-Fi 的安装和诊断脚本 |

## 仓库里没有的东西

下面这些没有放进仓库，自己编译或刷机时要另外准备：
- 高通 / 小米 / 微软的文件，只能个人使用：
  - GPU 固件、Wi-Fi / 蓝牙固件；
  - 高通 Windows 驱动包；
  - 原厂 DTB 和 ACPI 表（DSDT 取自其它 SM8250 设备的公开资料，改过后用于 elish）；
  - WinPE / Windows 镜像。
- 编译好的二进制：UEFI 镜像、驱动 `.sys`、DLL、内存盘。
- 测试签名证书和私钥：驱动用自签测试证书签名，需要在 Windows 里打开测试签名。
- 脚本里的本地路径写成了 `<ROOT>`（原来的工作目录）或 `D:\win11arm\...`，使用前要改成你自己的路径。

## 致谢 / 原作者

这个移植用到或参考了下面这些项目和作者的成果：

| 项目 / 作者 | 用在哪里 |
|---|---|
| [Renegade Project / edk2-msm](https://github.com/edk2-porting/edk2-msm) | UEFI 的基础源码树（BSD-2-Clause） |
| 朋友的 elish UEFI（v182 / v183） | GPU 刷入包用的 fgpu UEFI：内存识别、ESP 查找、USB 修复 |
| [lgs3137/windows_oem_xiaomi_elish](https://github.com/lgs3137/windows_oem_xiaomi_elish) | 26300 方案的 UEFI（Mu-Silicium）、驱动仓库和 install-all |
| [Mesa](https://gitlab.freedesktop.org/mesa/mesa)（freedreno / turnip、zink、d3d10umd） | GPU 用户态驱动和 Vulkan 驱动的基础（MIT） |
| Gustave Monce、[theR4K/SynapticsTouch](https://github.com/theR4K/SynapticsTouch)、Bingxing Wang | 触控驱动的基础（MIT） |
| [DXVK](https://github.com/doitsujin/dxvk) | D3D8–11 转 Vulkan（zlib） |
| [vkd3d-proton](https://github.com/HansKristian-Work/vkd3d-proton) | D3D12 转 Vulkan（LGPL-2.1） |
| [Khronos Vulkan-Loader](https://github.com/KhronosGroup/Vulkan-Loader) | Vulkan loader（Apache-2.0） |
| [utmapp/viogpu-wddm](https://github.com/utmapp/viogpu-wddm) | ARM64X 用户态驱动的做法参考 |
| Silicium 项目的 SM8250 ACPI 资料 | DSDT 参考（只在本地使用，没有放进仓库） |
| Linux 内核（msm/adreno、btqca、pcie-qcom、arm-smmu、gcc-sm8250 等） | 硬件初始化流程参考 |

## 许可

- 本仓库的原创部分（GPU KMD、elishclk、PEP、UEFI 里我们写的驱动、脚本、文档等）采用 [GPL-3.0-or-later](LICENSE)，版权所有 © 2026 sjkxciuciu。欢迎移植和修改；发布修改版或二进制时，必须同样以 GPL 开源并保留版权声明。
- 来自上游的文件保留各自原来的许可：Mesa 和触控驱动是 MIT，edk2 / edk2-msm 是 BSD-2-Clause-Patent。我们对 Mesa 源码树里文件的改动沿用 Mesa 的 MIT 许可，方便合回上游。
- GPU 固件和高通、小米、微软的驱动不在仓库里，也不在许可范围内。
