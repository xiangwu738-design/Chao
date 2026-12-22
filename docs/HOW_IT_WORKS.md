# 巢战运作说明

联机服务器已停用。现在的巢战由三部分组成：装在玩家电脑或手机上的**游戏客户端**、存放卡库和接收投稿的 **GitHub 仓库**，以及可选的 **DSH 制卡插件**。

```mermaid
flowchart TD
    A[玩家做卡<br>游戏内表单 / JSON<br>或 DSH 插件] --> B{本地校验}
    B -- 失败 --> C[修改，或发 Issue 反馈]
    B -- 通过 --> D[创建 Pull Request<br>文件进入 submissions/inbox]
    D --> E{GitHub Actions 校验}
    E -- 失败 --> F[自动开 Issue，并在 PR 留言]
    F -- 玩家修改后重新推送 --> E
    E -- 通过 --> G[维护者审核并合并 PR]
    G --> H[维护者运行 add_card 入库<br>写入 data/catalog.json]
    H --> I[git push 到 main]
    I --> J[玩家下次启动游戏<br>后台拉取新卡库]
```

## 一、游戏客户端

### 卡库从哪里来

| 来源 | 内容 | 使用时机 |
|---|---|---|
| 游戏包内 `data/` | 完整卡库、卡图、音效、表情 | 启动时安装，没有网络也能用 |
| GitHub `main` 分支 | 最新的 `data/catalog.json` | 启动后在后台拉取，连不上时改用 jsDelivr 镜像 |
| 本地档案 | 已安装的卡库、牌组和玩家自己做的卡 | 一直保留 |

### 启动时发生什么

1. 读取游戏包里的卡库并安装。首次启动会校验全部卡牌，之后只处理有变化的部分。
2. 进入游戏后，在后台请求 GitHub 上的卡库，不阻塞界面。
3. 进入卡库页时也会尝试更新，但最多 5 分钟检查一次。文件没变时 GitHub 返回 304，不会重复下载。

### 卡库更新的保护

- **版本号：** 每次入库，`catalog_version` 自动加一。客户端只接受比当前更高的版本，所以重启或读到 CDN 旧缓存都不会回退。
- **逐张校验：** 变化的卡牌都要核对指纹并重新编译。有一张不通过就整批放弃，继续用当前卡库。
- **镜像：** GitHub 优先。主线路 15 秒内没有响应时改用 jsDelivr，镜像有自己的缓存，新卡可能晚一些才到。
- **网络失败：** 不影响游戏，保留现有卡库，60 秒后进入卡库页可重试。

### 右上角的同步状态

| 显示 | 含义 |
|---|---|
| 检查更新中 | 正在连接 |
| 已是最新 | 已连上，没有更新的卡库 |
| 已更新 | 刚刚装好了新卡库 |
| 无法连接更新 | GitHub 和镜像都连不上，继续用现有卡库 |
| 校验失败，已保留当前卡库 | 新卡库有问题，或需要更新客户端 |

前缀“内置卡库”表示当前卡库和安装包相同，“GitHub 卡库”表示已经装了更新的版本。同步不需要登录账号。

### 媒体文件

卡图、音效和卡牌特效的文件名就是内容的 SHA-256。查找顺序是：游戏包 → 本地缓存 → 下载（chao.xiangwu.cc 镜像 → GitHub → jsDelivr）。下载后必须核对哈希才会使用并缓存。0.19.0 起卡图不再打进安装包，全部按需下载，同时最多 6 个。表情不随卡库更新，改动表情需要发新客户端。

### 已停用的功能

账号、共享牌组、战局统计和网页工坊。单人练习、局域网直连和联网对战（0.19.0 起）可用。

### 联网对战

0.19.0 起，对战页的“联网对战”通过 homeserver 上的中继（`wss://chao.xiangwu.cc/relay`）联机：房主建房得到 6 位房间号，对手和观众凭房间号加入。对局逻辑和局域网完全相同，仍由房主的游戏裁定，中继只转发数据包。0.19.1 起可以在联网对战面板登录 BHworks 账户（xiangwu.cc，与地下城联机共用）：中继校验令牌后，对局里显示账号名，打完的对局计入 https://xiangwu.cc/chao/stats/ 的统计。0.19.2 起联网对战必须登录，账户还要有 BHworks 的「游戏获取」权限（game_access，在主站后台勾选），由中继检查；局域网对战不需要账户。对战页以联网对战为主，练习场和局域网直连放在下方；0.20.1 起还有联机大厅（公开房间列表，可加入或观战）和随机匹配（`scripts/network/matchmaker.gd`），协议见 homeserver/README.md；没登录时首页公告栏推荐在 xiangwu.cc 注册统一账户。账户代码在 `scripts/network/bh_account.gd`，只保存令牌，不保存密码。登录可以输入账号密码（`/api/site/auth/token`），也可以用浏览器登录：游戏向 `/api/site/auth/device/start` 申请登录码并打开 xiangwu.cc 的确认页，再按 `interval` 轮询 `/api/site/auth/device/poll` 拿令牌。巢战原来的账号系统随旧服务器一起停用，0.19.1 起游戏里只剩 BHworks 登录；“档案”页的个人战绩和全服统计改为读取中继的 `/relay/stats`（`scripts/ui/player_hub.gd`）。客户端实现是 `scripts/network/relay_peer.gd`（一个 `MultiplayerPeerExtension`），服务器在 `homeserver/`，见那里的 README。

局域网房间可以观战（0.12.1 起）：在“局域网直连”里填房主地址后点“观战”，选择跟随房主或加入方。观战不需要牌组，每个房间最多 4 人；观众看到跟随一方的手牌，不能行动，房主会收到加入和离开的提示。实现在 `scripts/network/match_controller.gd`（`watch_game`、`_watch`），测试是 `tests/test_lan_watch.gd`，需要同时启动房主、观众和对手三个进程。

### 客户端更新

0.9.10 起，游戏启动时读取仓库里的 `release/client.json`，发现新版本会提示，在“设置 → 关于”中更新。0.19.0 起先读 chao.xiangwu.cc 镜像，再读 GitHub 和 jsDelivr；下载文件也是镜像优先。

- **更新包（0.19.0 起）：** 清单可以为 Windows 和 Android 各带一个更新包（`patches`），只含相对某个完整安装包（`base_build`）改动过的文件。安装包正是那个版本的玩家会下载更新包，存到 `user://updates/`，下次启动时由 `client_update.gd` 在其他脚本加载前载入。启动到主界面前崩溃的话，下一次启动会丢弃这个更新包，退回安装包版本。`client_update.gd` 本身、`project.godot`、全局类名（`class_name`）和 GDExtension 的改动无法用更新包发布，必须发完整安装包。

- **Windows：** 游戏从 GitHub Releases 下载新的 exe，核对大小和 SHA-256 后放在原来的文件夹，点“安装并重启”即切换到新版本，旧 exe 自动删除。文件夹不可写时下载到用户目录。
- **Android：** 在浏览器中打开 apk 下载链接，由系统安装器安装。只有用同一签名打包的 apk 才能覆盖安装。
- **签名：** `client.json` 用维护者本机的私钥签名，客户端只接受能用内置公钥验证的版本。仓库成员即使有写入权限，也无法替玩家换掉安装包。
- 0.9.9 及更早的版本没有这个功能，需要手动下载一次 0.9.10。
- 0.19.0 之前的客户端只接受不超过 512 MiB 的安装包，超过时整个清单都会被拒绝。0.16.0 到 0.18.0 正是因此收不到更新；`publish_client.mjs` 现在会拒绝超过这个大小的安装包。

## 二、玩家如何做卡

| 方式 | 适合 | 需要 |
|---|---|---|
| 游戏内表单 | 已有词条加简单效果组合 | 只要游戏 |
| 游戏内 JSON | 手写复杂效果 | 只要游戏 |
| DSH 插件 | 用自然语言描述卡牌，AI 代写 | DSH Desktop 和自己的 DeepSeek 密钥 |

三种方式生成的是同一种卡牌定义（CardSpec），校验规则也相同。新词条不能由玩家自行创建，需要时发 Issue。

## 三、提交与校验

### 提交

0.10 起统一按卡包提交：玩家在“我做的卡”里勾选 1 至 20 张卡，点“打包提交”，填写卡包名称并确认已经组牌试玩过。游戏生成一个文件夹，内有 `pack-<哈希>.pack.json` 和可选的卡面 `pack-<哈希>-<卡牌哈希>.png`，并打开 GitHub 上传页面，玩家把全部文件拖进去，选择 Propose changes 创建 PR。手机端改为复制卡包内容到新建文件页。

“导入卡包”可以把任何卡包导入本地卡库，组牌试玩。格式详见 [卡牌提交与入库](CARD_SUBMISSIONS.md)。整包一起校验、一起入库，任何一张卡不通过，整包都不入库。

### PR 自动校验

PR 改动 `submissions/inbox/` 时，`submission-opened.yml` 触发 `.github/workflows/validate-submission.yml`（另外每 15 分钟补查一次还没有结果的 PR），检查：

- 只改动了允许的路径，文件名符合规则。
- 卡牌能按游戏规则编译，内容哈希一致。
- 阵营存在，引用的媒体存在，卡库里没有完全相同的卡。
- 卡图是 PNG，不超过 2 MiB，边长不超过 1024。

失败时自动创建 `[报错] 卡牌提交 #<PR> 校验失败` Issue。玩家修改后重新校验，通过后 Issue 自动关闭。

**安全边界：** GitHub 从 2026 年 12 月起默认禁止公开仓库使用 `pull_request_target`。PR 触发的工作流没有任何权限，只负责唤醒校验；校验由 `workflow_run` 启动，需要创建 Issue 的权限，只运行主分支上的代码。PR 里的文件只作为数据下载，不会被执行。

### 报错入口

| 场景 | 去向 |
|---|---|
| 游戏内校验失败 | 点击“把报错发到 Issue”，错误和卡牌自动填入 |
| 其他问题或需要新机制 | 设置 → 关于 → 反馈问题 |
| PR 校验失败 | 自动开 Issue |
| DSH 插件反复失败或机制不支持 | AI 生成预填的 Issue 链接，由玩家提交 |

## 四、维护者入库

校验通过的 PR 需要你审核并合并。合并后卡牌还没有进入游戏，还要入库。

### 在 DSH 里审核和发布

有仓库写入权限的成员可以用 DSH 插件完成审核和入库，不需要本地克隆仓库。`chao_approve_pr` 依次检查：最新提交的校验结果、用当前卡库重新校验、合并时锁定提交号，然后用一次提交写入卡库、卡图和投稿目录的移动。别人抢先推送时会基于新版本重做。校验失败的 PR 不能合并，Issue 由维护者自己处理。

### 一键入库

```bash
node tools/library/sync_inbox.mjs
```

脚本会拉取已合并的投稿，按卡包列出每张卡的名称、作者和规则并逐包询问，然后检查卡库，最后确认后提交并推送。校验失败的卡会跳过，文件留在投稿目录。

- `--dry-run`：只预览，不写入。
- `--all`：不逐张询问，收录全部通过校验的卡，推送前仍会确认。

投稿目录里的文件不一定都打算收录，使用 `--all` 前请先预览。

需要单独处理某张卡时，用下面的命令：

```bash
git pull
cd server && npm ci && cd ..
node tools/library/add_card.mjs submissions/inbox/pack-xxxxxxxxxxxx.pack.json --dry-run
node tools/library/add_card.mjs submissions/inbox/pack-xxxxxxxxxxxx.pack.json
node tools/library/validate_catalog.mjs
git add -A
git commit -m "收录新卡"
git push
```

`add_card` 会写入 `data/catalog.json`、把卡图放进 `data/art/`、更新版本号，并把投稿文件移到 `submissions/accepted/`。推送后玩家下次启动就能拿到。

- 修改已有卡牌：投稿带 `replaces` 字段时自动替换，手动处理时加 `--replace <card_id>`。原作者、卡包和登记时间保持不变。
- 指定卡包：加 `--series <编号>`。
- 不要手工编辑 `data/catalog.json`，指纹由脚本维护。

**只有新增规则或机制时才需要发新客户端。** 旧客户端校验不了新卡时，会保留当前卡库。

## 五、DSH 制卡插件

插件位于 `plugins/chao-cards`，运行在 DeepSeek Harness 里。DSH 负责密钥、模型和对话，插件提供一个技能和一组工具，密钥不经过插件。

```mermaid
sequenceDiagram
    participant 玩家
    participant AI as DSH 中的 AI
    participant 插件
    participant 游戏 as Frontline.exe
    玩家->>AI: 描述卡牌
    AI->>玩家: 追问缺少的细节
    AI->>插件: 读规则，查词条和阵营
    AI->>插件: 校验卡牌
    插件-->>AI: 错误路径和原因
    AI->>插件: 修改后实战试卡
    插件->>游戏: 无界面运行
    游戏-->>插件: 逐步战报
    插件-->>AI: 战报
    AI->>玩家: 展示规则和试卡结果，请求确认
    玩家->>AI: 确认并提供署名
    AI->>插件: 保存
    插件-->>玩家: 弹出确认框，创建 PR
    AI->>插件: 读取校验结果，失败时修改并更新 PR
```

| 工具 | 作用 |
|---|---|
| `chao_rules` | 分页读取制卡规则 |
| `chao_card_schema` | 查询卡牌和单个效果的结构 |
| `chao_catalog` | 查询词条、阵营和已有卡牌 |
| `chao_validate_card` | 按 PR 校验的同一套规则检查 |
| `chao_trial_card` | 在真实游戏引擎里试玩 |
| `chao_save_pack` | 把多张卡打成卡包保存到本机，可导入游戏试玩 |
| `chao_submit_pack` | 用玩家的 `gh` 登录把整个卡包提交为一个 PR，需要确认 |
| `chao_pr_status` | 查询 PR 的校验结果和错误原因 |
| `chao_update_pack` | 把修改后的整个卡包推送到自己的 PR，需要确认 |
| `chao_get_card` | 读取已有卡牌的完整定义，用于修改旧牌 |
| `chao_review_queue` | 列出待审核的 PR 和待发布的投稿，需要写入权限 |
| `chao_approve_pr` | 通过并合并校验通过的 PR，然后发布，需要确认和写入权限 |
| `chao_publish_inbox` | 发布已合并但未入库的投稿，需要确认和写入权限 |
| `chao_plugin_update` | 检查新版插件，确认后下载、校验并安装 |
| `chao_report_issue` | 生成预填的 Issue 链接，也可确认后直接发布 |

玩家安装并登录 GitHub CLI 后，AI 可以直接创建 PR 和 Issue，每次都会弹出确认框。没有 `gh` 时给出卡包文件夹和上传链接，由玩家在浏览器里完成。

卡包保存在用户目录的 `巢战卡牌/packs/pack-xxx` 文件夹，里面的 `.pack.json` 可以在游戏“创作工坊 → 导入卡包”里导入试玩，整个文件夹可以直接上传到 GitHub。

规则校验代码和规则文档都打包在插件里。卡牌数据优先在线读取最新版，连不上时用插件自带的版本。游戏规则变化后需要重新打包插件，见 [插件说明](../plugins/chao-cards/README.md)。

## 六、实战试卡

规则校验只能确认卡牌合法，实战试卡用来确认效果对不对。插件在后台启动游戏，不开窗口：

```text
Frontline-0.9.8.exe --headless -- --card-trial=<任务文件> --card-trial-out=<结果文件>
```

游戏用真实的战斗引擎搭局面，把卡放进手牌，再按卡牌类型执行：

| 类型 | 默认流程 |
|---|---|
| 单位 | 打出 → 过回合 → 推进 → 攻击 → 主动能力 → 过回合 → 被消灭 |
| 指令、场地 | 打出 → 过两个回合 |
| 反制 | 伏置 → 对手行动 → 过回合 |
| 总部 | 作为总部开局，过两个回合 |

每一步返回动作状态、战斗日志、双方总部血量、指挥点、手牌和场上单位。当前局面下不合法的动作标记为 `skipped`，不算失败。

AI 可以通过 `scenario` 调整局面，测试条件效果：

| 字段 | 含义 |
|---|---|
| `my_units`、`enemy_units` | 双方初始单位 |
| `credits` | 我方指挥点 |
| `actions` | 自定义步骤：`play`、`move`、`attack`、`activate`、`end_turn`、`enemy_ai`、`kill` |
| `target_index`、`attack_target_index`、`activate_index` | 选择第几个目标或能力 |
| `choices` | 依次回答效果中的选择 |

试卡需要 Windows 版 0.9.8 或更新版本。第一次使用时，AI 会询问 `Frontline-*.exe` 的路径，之后会记住。安卓版不支持。

## 七、发布新版本

| 改动 | 需要做什么 |
|---|---|
| 新卡、修改卡牌、新卡图 | `add_card` 后 `git push`，玩家自动更新 |
| 新规则、新机制、新表情、界面改动 | 导出新客户端，按下面的步骤发布 |
| 规则变化且要用 AI 制卡 | 提高插件版本号，运行 `node build.mjs` 和 `npm pack`，发布标签为 `plugin-v<版本>` 的 Release |

发布客户端：

1. 提高 `scripts/client_update.gd` 的 `BASE_BUILD`、`BASE_VERSION` 和 `export_presets.cfg` 的版本号，导出 exe 和 apk。
2. 创建标签为 `v<版本>` 的 Release，上传 `Frontline-<版本>.exe` 和 `Frontline-<版本>.apk`。
3. 签名清单，然后提交并推送 `release/client.json`：

   ```bash
   node tools/publish_client.mjs --version <版本> --build <构建号> --exe build/Frontline-<版本>.exe --apk build/Frontline-<版本>.apk --key ../update_private.pem --notes notes.md
   ```

   要同时发布更新包时（0.19.1 起），先用基础包导出只含改动的更新包，上传到同一个 Release，再在签名时加上：

   ```bash
   godot --headless --path . --export-patch "Windows Desktop" build/Frontline-<版本>-windows.pck --patches ../bases/base-1900-windows.pck
   godot --headless --path . --export-patch "Android" build/Frontline-<版本>-android.pck --patches ../bases/base-1900-android.pck
   node tools/publish_client.mjs ... --patch-base 1900 --patch-windows build/Frontline-<版本>-windows.pck --patch-android build/Frontline-<版本>-android.pck
   ```

   基础包 `base-<build>-windows.pck`、`base-<build>-android.pck` 在每次发完整安装包时用 `--export-pack` 导出，存在 `.runtime/bases`（不在仓库里）。改了 `client_update.gd`、`project.godot`、类名或 GDExtension 时不能出更新包，要提高 `BASE_BUILD` 发完整安装包并导出新的基础包。

   自动更新只替换 exe。0.20 起游戏不再附带 Live2D 组件（GDCubism），角色一律显示立绘；清单里不再写 `--live2d`，旧版本也就不会再提示下载那个 DLL。

签名私钥是 `.runtime/update_private.pem`，不在仓库里，请离线备份。私钥丢失后，只能发布带新公钥的客户端，并让玩家手动更新一次。

插件不会自动同步规则：它打包了一份校验代码，游戏新增机制后必须发布新版插件。成员在 DSH 里说“更新插件”即可安装（0.5.1 起），或在 PowerShell 运行 `irm https://raw.githubusercontent.com/xiangwu738-design/Chao/main/tools/update_plugin.ps1 | iex`。插件只认 `plugin-v*` 标签下名为 `dsh-plugin-chao-cards-<版本>.tgz` 的安装包，并核对 GitHub 提供的 SHA-256。

安卓包使用 `交付/chao-android-release.keystore` 签名，这个文件和同目录的密码文件不在仓库里，请离线备份。丢失后玩家将无法覆盖升级。

## 八、卡库网页

只读页面，托管在 GitHub Pages：<https://xiangwu738-design.github.io/Chao/>。可以查看卡牌（含搜索和筛选）、阵营、词条和表情，不能制作、提交或登录，提交仍然走游戏内表单或 DSH 插件。

- **数据：** 网页打开时直接读取仓库的 `data/catalog.json` 和卡图，GitHub 连不上时改用 jsDelivr 镜像。卡图下载后按文件名校验 SHA-256。
- **更新：** 卡牌推送后最多约 5 分钟显示，不需要重新部署。走镜像时可能晚一些。
- **部署：** 只有 `web/`、`tools/site/` 或工作流本身改动时，`.github/workflows/pages.yml` 才会重新发布。
- **首次开启：** 仓库 Settings → Pages → Source 选 GitHub Actions。

本地组装，输出到 `build/site`：

```bash
node tools/site/build_viewer.mjs
```

## 九、目录速查

| 路径 | 内容 |
|---|---|
| `data/` | 内置卡库和媒体 |
| `submissions/inbox/` | 待入库的投稿 |
| `submissions/accepted/` | 已入库的投稿 |
| `tools/library/` | 入库和校验脚本 |
| `.github/` | PR 校验工作流和 Issue 模板 |
| `plugins/chao-cards/` | DSH 制卡插件 |
| `web/viewer.*`、`tools/site/` | 卡库网页；`web/` 里的其他页面是旧版工坊，只有被卡库网页引用的模块才会发布 |
| `scripts/core/card_trial.gd` | 实战试卡 |
| `server/src/` | 仅保留给校验脚本使用，不需要部署 |
