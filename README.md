# SPP Console Bridge for macOS

<p align="center">
  <img src="assets/AppIcon.png" width="180" alt="SPP Console Bridge 串口桥接 App 图标">
</p>

<p align="center">
  解决 macOS 蓝牙串口 Console 断开后无法重连的问题
</p>

[English](README_EN.md) | 中文

## 什么时候需要它？

如果你使用 **Mac + RS232 蓝牙串口适配器** 管理交换机、路由器或防火墙，并遇到以下情况，这个工具可能正是你需要的：

- Bluetooth Classic SPP 适配器第一次配对后可以正常使用。
- SecureCRT 等终端断开、Mac 休眠或蓝牙适配器重新开机后，Console 无法再次连接。
- 终端软件能够打开 macOS 的 `/dev/cu.*` 蓝牙串口，但设备仍显示未连接，或者终端没有任何收发数据。
- 只有在 macOS 中“忽略此设备”并重新配对，Console 才能暂时恢复。
- 同一个蓝牙 Console 在 Windows 上能够正常反复连接，但在较新的 macOS 或 Apple Silicon Mac 上重连异常。

SPP Console Bridge 不使用容易进入异常状态的 macOS 虚拟蓝牙串口，而是直接建立 **Bluetooth Classic RFCOMM** 连接，再将 Console 字节流桥接到仅本机可访问的 **Raw TCP** 端口。SecureCRT、`nc` 以及其他支持 Raw TCP 的终端客户端都可以连接。

目前已使用 WAVARCL/蓝淇 `WF610A(SPP)` 验证，但程序不绑定这个型号，可选择任意已配对的 Bluetooth Classic SPP/RFCOMM 串口设备。

## 下载与安装

1. 打开 [Releases](https://github.com/oahc-zhang/macos-spp-console-bridge/releases/latest)，下载 `SPP-Console-Bridge-v0.1.0-macOS.zip`。
2. 解压 ZIP，将 `SPP Console Bridge.app` 移到“应用程序”目录。
3. 当前公开版本使用 ad-hoc 签名，尚未经过 Apple Developer ID 公证。第一次启动时，请在 Finder 中右键点击 App 并选择“打开”；如果仍被阻止，请前往“系统设置 → 隐私与安全性”确认打开。

也可以按照后面的[构建说明](#构建)从源码自行构建。

## 界面预览

<p align="center">
  <img src="assets/screenshot-main.jpg" width="900" alt="SPP Console Bridge 在 macOS 上的运行界面">
</p>

<p align="center">
  已连接 Bluetooth Classic SPP 适配器并监听本机 Raw TCP 端口
</p>

## 连接路径

```text
SecureCRT / nc
      ↓ Raw TCP
127.0.0.1:<port>
      ↓
SPP Console Bridge
      ↓ Bluetooth Classic RFCOMM
RS232 Bluetooth adapter
      ↓
Switch / Router Console
```

## 主要功能

- 从 macOS 已配对设备中选择目标，无硬编码蓝牙地址。
- 可配置 RFCOMM 通道、波特率和本地 TCP 端口。
- 适配器断电、RFCOMM 中断或 Mac 唤醒后自动重连。
- 保存上次配置并可自动启动。
- 只监听 `127.0.0.1`，不暴露到局域网。
- 不记录 Console 收发内容，仅记录连接状态和字节计数。
- 日志单文件最大 1 MiB，保留三个历史文件。
- Universal Binary，同时支持 Apple Silicon 和 Intel Mac。
- 采用通用串口连接器意象的项目专属 App 图标，构建时自动生成多尺寸 ICNS 资源。

## 已验证环境

| 项目 | 测试值 |
|---|---|
| macOS | 26.5.2 |
| Mac | Apple Silicon M2 |
| 适配器 | WAVARCL/蓝淇 WF610A(SPP) |
| RFCOMM 通道 | 1 |
| Console 参数 | 9600 8N1 |
| 终端软件 | iTerm2/SecureCRT Raw Session |

## 使用方法

1. 在 macOS 系统设置中完成 SPP 适配器配对。
2. 启动 `SPP Console Bridge.app`，允许蓝牙访问。
3. 在 `Paired device` 中选择适配器。
4. 设置 RFCOMM 通道、波特率和 TCP 端口。常见 SPP 设备默认通道为 `1`。
5. 点击 `Start bridge`，等待状态显示 `Bluetooth: connected`。
6. 使用任意支持 Raw TCP 的终端客户端连接。以 SecureCRT 为例，新建 Session：

   | 参数 | 值 |
   |---|---|
   | Protocol | `Raw` |
   | Hostname | `127.0.0.1` |
   | Port | 与 App 中的 TCP port 一致，默认 `2610` |

一次只保留一个本地 TCP 客户端，新连接会替换旧连接。不要同时打开 macOS 创建的 `/dev/cu.*` Serial Session。

## 构建

仅需 macOS Command Line Tools：

```zsh
git clone https://github.com/oahc-zhang/macos-spp-console-bridge.git
cd macos-spp-console-bridge
zsh ./build.sh
```

输出：

```text
build/SPP Console Bridge.app
build/SPP-Console-Bridge-v0.1.0-macOS.zip
```

当前构建使用 ad-hoc 签名，并未经过 Apple Developer ID 公证。公开下载版首次启动时可能需要在 Finder 中右键选择“打开”，或前往“系统设置 → 隐私与安全性”确认打开。

App 图标的发布源文件位于 `assets/AppIcon.png`，原始生成图保存在 `assets/source/AppIcon-serial-original.png`；`build.sh` 会自动生成并嵌入 `AppIcon.icns`。

## 日志和隐私

```text
~/Library/Logs/SPPConsoleBridge/bridge.log
```

日志只包含：

- 设备名称和蓝牙地址；
- 连接、断开和重试状态；
- RFCOMM 连接句柄、MTU 和收发字节计数。

不会记录用户名、密码、交换机配置或任何 Console 数据内容。提交 Issue 前请自行决定是否隐藏蓝牙地址。

## 已知限制

- 仅适用于 Bluetooth Classic SPP/RFCOMM，不支持 BLE UART。
- 当前为字节流桥接，不支持 Serial BREAK、DTR/RTS 等线路控制。
- 需要先由 macOS 完成配对；删除配对记录后必须重新配对。
- RFCOMM 通道需要设备提供正确的 SPP 服务，默认值 `1` 并非适用于所有硬件。
- Apple 的 IOBluetooth 接口属于旧式 macOS API，未来系统版本可能改变行为。

## 安全

- TCP 服务强制绑定 `127.0.0.1`，局域网设备无法访问。
- Raw TCP 不提供身份认证；同一台 Mac 上的其他本地进程仍可能连接该端口并替换当前终端客户端。请勿在不可信或多人共用的 Mac 上保留已连接的高权限设备 Console。
- 程序不包含网络遥测、更新检查或外部服务器连接。
- 不修改系统蓝牙配置、配对记录或终端软件配置。

## 关于作者与 AI

作者只是一名普通的网络工程师，并非软件开发者。这个项目源于工作中实际遇到的 macOS 蓝牙 Console 重连问题：最初只是想做一个自己能用的解决办法，验证有效后，也希望把它分享给遇到相同困扰的同行。

本 App 的程序代码、界面和图标均由 AI 根据作者的需求描述生成，配套文档也主要由 AI 协助整理；作者负责提出需求、在真实环境中测试并发布项目。由于作者的软件开发经验有限，项目可能仍有未发现的问题，欢迎提交 Issue、测试结果或改进建议。

## 第三方商标

Mac 和 macOS 是 Apple Inc. 的商标；Bluetooth 文字标志和图形标志归 Bluetooth SIG, Inc. 所有；SecureCRT 是 VanDyke Software, Inc. 的注册商标。文中出现的其他产品名称、型号和商标归各自权利人所有，仅用于说明兼容性、故障现象或已验证环境，不表示相关权利人对本项目的授权、赞助、认可或从属关系。

## 许可证

[MIT License](LICENSE)
