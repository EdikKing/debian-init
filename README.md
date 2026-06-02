# Debian 一键初始化脚本

> 一款面向 Debian 11+ 服务器的交互式初始化与运维工具,涵盖系统配置、安全加固、性能优化与日常监控。

![Version](https://img.shields.io/badge/version-v1.0.0-blue.svg)
![Platform](https://img.shields.io/badge/platform-Debian%2011%2B-red.svg)
![Shell](https://img.shields.io/badge/shell-bash-green.svg)
![License](https://img.shields.io/badge/license-MIT-lightgrey.svg)

---

## 项目简介

`debian-init.sh` 是一个**单文件、零依赖、开箱即用**的 Bash 脚本。它通过交互式菜单,将新机器到手后繁琐、容易出错的初始化操作(改 SSH、换源、装工具、加固、优化等)整合为一个统一的入口,适合个人 VPS、测试环境、家庭实验室以及 PVE 虚拟化节点快速部署。

**参考项目:** [Mapleawaa/PVE-Tools-9](https://github.com/Mapleawaa/PVE-Tools-9)

---

## 核心特性

| 模块 | 功能 | 主要动作 |
| --- | --- | --- |
| 🚀 **初始化配置** | Root SSH / 软件源 / 常用工具 / service 修复 | 配置 Root SSH 登录、切换清华/中科大/阿里等国内镜像源、批量安装常用工具、修复 `service` 命令 |
| ⚙️ **系统基础配置** | 时区 / Locale / 主机名 / Swap | 可视化选择时区与语言、配置主机名、按需创建 Swap 文件 |
| 🔒 **安全加固** | UFW / Fail2Ban / SSH 密钥 / 自动更新 | 防火墙规则、暴力破解防护、SSH 公钥免密登录、apt 自动安全更新 |
| ⚡ **性能优化** | BBR / sysctl / journald | 一键启用 BBR 拥塞控制、根据内存动态生成 sysctl 调优参数、限制 journal 日志体积 |
| 📊 **监控与运维** | 工具包 / 定时任务 / 系统摘要 | 安装常用运维工具、配置 crontab 备份任务、生成系统运行状态摘要 |

---

## 快速开始

### 环境要求

- **操作系统:** Debian 11 (Bullseye) 及以上版本 (Debian 12 / 13 同样适用)
- **权限:** root 权限
- **网络:** 脚本会下载软件包,需保证网络畅通
- **兼容性:** 通过 `set -euo pipefail` + `DEBIAN_FRONTEND=noninteractive` 保证运行健壮

### 使用方法

```bash
# 1. 下载脚本
wget https://raw.githubusercontent.com/your-repo/debian-init/main/debian-init.sh

# 2. 赋予执行权限
chmod +x debian-init.sh

# 3. 以 root 身份运行
sudo ./debian-init.sh
```

> 脚本启动后会进入交互式主菜单,根据提示输入对应数字即可,所有危险操作均有二次确认。

---

## 主菜单预览

```
============================================
       Debian 系统初始化脚本  v1.0.0
============================================
  1) 初始化配置              - Root SSH / 软件源 / 常用工具 / service修复
  2) 系统基础配置            - 时区 / Locale / 主机名 / Swap
  3) 安全加固                - UFW / Fail2Ban / SSH密钥 / 自动更新
  4) 性能优化                - BBR / sysctl / journald
  5) 监控与运维              - 工具包 / 定时任务 / 系统摘要
  0) 退出脚本
============================================
```

---

## 详细功能说明

### 1. 初始化配置

- **配置 Root SSH 登录**  
  自动备份 `/etc/ssh/sshd_config` 至 `*.bak`,通过 `sed` 智能替换 `PermitRootLogin` 与 `PasswordAuthentication` 配置项,重启 SSH 服务并校验运行状态。

- **更换软件源为国内镜像**  
  内置清华、中科大、阿里、网易、华为、腾讯六大镜像源,根据当前系统版本(Bullseye / Bookworm)自动生成对应 `sources.list`。

- **安装常用工具**  
  批量安装 `sudo curl wget git vim net-tools htop unzip ca-certificates gnupg lsb-release apt-transport-https`。

- **修复 service 命令**  
  安装 `sysvinit-utils` 并修复 `/etc/profile.d` 的 `PATH`,解决 Debian 12+ 中 `service` 命令缺失问题。

- **一键执行全部**  
  顺序执行以上 4 项,适合新机器一次配置到位。

### 2. 系统基础配置

- **时区设置**  
  提供上海/东京/新加坡/首尔/纽约/伦敦等 6 个常用时区快捷选择,也支持手动输入任意 IANA 时区名称。

- **Locale 配置**  
  支持 `zh_CN.UTF-8`、`en_US.UTF-8` 以及双语组合,自动备份 `/etc/locale.gen`。

- **主机名配置**  
  校验主机名合法性(符合 RFC 1123),同步更新 `/etc/hostname` 与 `/etc/hosts`。

- **Swap 管理**  
  智能推荐 Swap 大小(根据物理内存),支持创建、删除与状态查询。

### 3. 安全加固

| 序号 | 项目 | 默认策略 |
| --- | --- | --- |
| 1 | **UFW 防火墙** | 默认拒绝入站、允许出站,按需开放 SSH/HTTP/HTTPS |
| 2 | **Fail2Ban 防护** | 启用 SSH jail,封禁 5 次失败登录,封禁时长可配 |
| 3 | **SSH 密钥登录** | 自动生成密钥对或导入已有公钥,关闭密码登录 |
| 4 | **自动安全更新** | 配置 `unattended-upgrades` 自动安装安全补丁 |
| 5 | **禁用 root 密码登录** | 设置 `PermitRootLogin prohibit-password`,强制使用密钥 |

> 进入子菜单后会动态展示每项的 **「已安装/已启用」** 状态标签,便于回顾当前系统安全水位。

### 4. 性能优化

- **BBR 拥塞控制**  
  自动检测内核版本(需 ≥ 4.9),写入 `/etc/sysctl.d/99-bbr.conf`,启用 `tcp_bbr` + `fq` 队列规则。

- **sysctl 内核调优**  
  根据物理内存大小动态调整:
  - 内存 < 1GB:`swappiness=20`,`somaxconn=2048`
  - 内存 1~8GB:`swappiness=10`,`somaxconn=4096`
  - 内存 ≥ 8GB:`swappiness=5`,`somaxconn=8192`
  
  涵盖连接跟踪、文件句柄、TCP 缓冲区、虚拟内存等数十项核心参数。

- **journald 日志优化**  
  限制日志最大占用 200M,保留最近 7 天,自动清理过期日志。

### 5. 监控与运维

- **运维工具包**  
  可选安装 `iftop iotop nethogs sysstat ncdu tmux nmap tree jq`,并提供一键卸载入口。

- **定时任务**  
  通过 `crontab` 配置每日/每周的系统摘要与日志清理任务,可随时启用或删除。

- **系统摘要**  
  汇总显示主机名、内核、系统版本、运行时间、负载、内存、磁盘、网络等关键指标。

---

## 文件与备份策略

脚本在修改任何系统配置前都会自动创建 `.bak` 备份:

| 原文件 | 备份路径 |
| --- | --- |
| `/etc/ssh/sshd_config` | `/etc/ssh/sshd_config.bak` |
| `/etc/locale.gen` | `/etc/locale.gen.bak` |
| `/etc/apt/sources.list` | `/etc/apt/sources.list.bak` |
| 定时任务 | 用户 crontab 自动保存 |

如需回滚任意模块,直接恢复对应 `.bak` 文件即可。

---

## 安全说明

- 脚本**强制要求 root 权限**,非 root 运行会直接退出。
- 所有危险操作(如禁用 BBR、删除 Swap、修改 SSH 配置)均有 **y/N 二次确认**。
- 启用了 `set -euo pipefail`,任何命令失败立即终止,避免半完成状态。
- 通过 `DEBIAN_FRONTEND=noninteractive` 避免 apt/dpkg 弹出交互式配置界面。
- **强烈建议在首次使用前对重要数据进行备份**,尤其是在生产环境。

---

## 常见问题 (FAQ)

**Q: Debian 10 能否使用?**  
A: 脚本主要针对 Debian 11+ 设计。在 Debian 10 上 BBR 与部分新特性可能不可用,建议升级到 Debian 11/12。

**Q: 是否会覆盖我现有的 SSH 配置?**  
A: 会先备份到 `sshd_config.bak`,但 `PermitRootLogin` 和 `PasswordAuthentication` 会被脚本接管。如需保留自定义配置,请在执行前手动合并。

**Q: 执行到一半出错怎么办?**  
A: 脚本采用严格模式,出错会立即退出。已修改的配置可以通过对应的 `.bak` 文件恢复,然后跳过出错步骤重新执行。

**Q: 能否在 PVE 容器(LXC)中使用?**  
A: 大部分功能可用,但 BBR 需要宿主机内核支持;systemctl 相关功能在 LXC 容器内可能受限。

**Q: 脚本会记录日志吗?**  
A: 当前版本所有输出直接显示在终端,可通过 `script` 或 `tee` 重定向保存:
```bash
sudo ./debian-init.sh 2>&1 | tee -a debian-init.log
```

---

## 路线图

- [ ] 支持 Ubuntu LTS 系统
- [ ] 增加 Nginx/Caddy 反向代理一键安装
- [ ] 增加 Docker / Docker Compose 部署模块
- [ ] 支持非交互式命令行参数 (`--all` / `--security-only`)
- [ ] 增加操作审计日志与回滚机制

---

## 贡献与反馈

欢迎提交 Issue 与 Pull Request 来改进脚本。提交前请确保:

1. 在 Debian 11 / 12 真实环境测试通过
2. 保持与现有代码风格一致(函数命名、注释、缩进)
3. 新增功能需在主菜单同步更新提示

---

## 许可证

本项目基于 [MIT License](LICENSE) 开源。

---

## 致谢

- 灵感与部分配置参考自 [Mapleawaa/PVE-Tools-9](https://github.com/Mapleawaa/PVE-Tools-9)
- 感谢所有 Debian / Linux 社区的优质文档
