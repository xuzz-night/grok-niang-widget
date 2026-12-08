# Grok 娘 · Grok Build 周额度挂件

桌面余额插件。额度读取借鉴 Codex「GPT 娘」的 Grok Build 接口；对话框、按压、音效、碎碎念借鉴本机 Grok Desktop Suite（不含壁纸引擎联动）。

## 功能

- 读取 `~/.grok/auth.json`，查询 Grok Build 每周剩余额度
- **点角色**：第 1 次显示额度，第 2–4 次碎碎念；之后只换表情（每次点击刷新 2 秒计时，停点满 2 秒才重置）
- **点气泡**：同样按次数推进；超过 4 次后收起气泡，只换表情
- 额度报错时气泡内可 **重连**
- 可拖动（贴边吸附）；拖到屏幕左侧自动镜像
- 约 30 秒自动换表情 + 特效
- 右键菜单：刷新 / 碎碎念 / 重连 / 换表情 / 声音 / 置顶 / 缩放 / 退出
- 支持开机启动

## 安装

1. 安装 **Node.js 20+**
2. 终端登录：`grok login`（网络需可达 `auth.x.ai`，必要时设代理）
3. 双击 **`install.cmd`**（推荐英文启动器）

日常打开：`open.cmd`  
停用：`uninstall.cmd`

> 若中文名 `安装Grok娘.cmd` 提示找不到路径，改用英文 `install.cmd`。

## 目录结构

```
cursor余额插件/
  install.cmd / open.cmd / uninstall.cmd   # 英文启动器（推荐）
  安装Grok娘.cmd / 打开Grok娘.cmd / 停用Grok娘.cmd
  语录.txt                                  # 语录源（安装时同步到数据目录）
  README.md
  app/                                      # 运行时（勿随意挪动）
    widget.ps1 / widget.xaml                # WPF 挂件
    launch.vbs                              # 开机/打开入口
    Install.ps1 / Uninstall.ps1
    installation.json                       # 本机安装信息（含绝对路径）
    runtime/                                # grok.mjs + watch.mjs
    assets/
      expressions/                          # 表情图 + expressions.json
      effects/ / press.wav / release.wav
    tests/
```

个人数据：`%LOCALAPPDATA%\GrokNiangUsage\state`  
开机快捷方式：`%APPDATA%\...\Startup\Grok娘额度.lnk` → `app\launch.vbs`

> **不要移动或重命名 `app\` 与项目根目录**，除非同步更新开机快捷方式并重新运行 `install.cmd`。

## 网络

默认优先环境变量代理（`HTTPS_PROXY` / `GROK_HTTP_PROXY`）；本机 `127.0.0.1:10808` 可连通也会走它。禁用：

```bat
set GROK_DISABLE_HTTP_PROXY=1
```

## 许可

代码 MIT。角色图片仅供本挂件非商业展示使用。
