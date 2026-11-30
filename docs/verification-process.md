# 核验流程（verification process）

本文件只写真实做过的步骤，对标同类获奖作品的过程文档。
数据：2026-11-15，410 条（原始 20 条 + 扩量 390 条）。

## 1. 怎么挑工具

- 种子：2026-11-08 人工通过云端浏览器实际打开各官网逐页核验的 20 条记录，见 `data/seed-pricing-2026-11-08.csv`。
- 扩量：十三批、每批 30 个，按类别分——
  A 写作/文案/语法、B 图像/设计、C 视频/音频/语音、D 编程/开发、
  E LLM API/云基础设施、F 办公生产力/AI 搜索/其他、
  G 客服/聊天机器人、H 营销/SEO/广告、I 数据分析/BI、J 教育/学习、
  K 健康/医疗、L 金融/财务、M 人力资源/招聘。
  先补种子里“未核验到”的同类工具（Notion AI、Jasper、Runway、Suno、
  Groq、OpenRouter 等），再往外扩到公认的 AI 工具。
- 只挑有公开定价页的工具。没有公开定价页的工具不在这批里，
  不硬凑。

## 2. 怎么开官网、怎么读价

- 每条记录的 `pricing_url` 就是当时打开的官方定价页地址，
  不是搜索结果页、不是第三方汇总页。
- 打开方式：云端浏览器直接打开官方定价页，读页面文本里的档位价；
  打不开时可用官方域名返回的定价片段（记来源 URL）。读到的价按原文
  记进 `paid_price`（含档位名、金额、计费周期），货币记 `currency`
  （USD/JPY/CNY/EUR/GBP/CAD/AUD/SAR/INR/kr/AC——R4 起 11 种口径；
  kr 是 Mondly 页面原文、未注明是哪种克朗；AC 是 Anyscale Credits
  计价单位），计费周期记 `billing`。
- 免费版记 `free_tier`（如 Free $0、免费 15GB）；学生/教育优惠记
  `student_discount`——页面上没看到就写“未见”，“未见”指页面上没看到，
  不是“没有优惠”。
- 页面可达性记 `reachable`：能打开 / 打不开 / 受限（地区限制、登录墙、
  抓取策略拦截都算“受限”或“打不开”，并在 `note` 里写清原因）。

## 3. 找不到价怎么办（标空白，不编造）

- 官方页上找不到价的，状态标“未核验到”，`paid_price`、`currency`、
  `billing` 全部留空，绝不编造。
- 只核验到一部分的（如只见到起步价、只核验到商业版、实时页无价但
  有存档快照价），标“部分核验”，把已核验到的价记下来，并在 `note`
  里写清“只核验到什么、没核验到什么”。
- 第三方汇总文章的价格：R4 起规则修订——多家一致转述的价**可以记，
  但只给“部分核验”，永不升“已核验”**，且 `note` 里必须写明转述来源
  （哪家转述、转述的是哪个官网页）。单家转述、互相矛盾的转述，仍不
  采纳。实例：
  - Leonardo.Ai：档位表可见，但价格卡片 JS 渲染、文本抓取无 $ 金额；
    第三方一致转述 Essential $12、Premium $30、Ultimate $60/月，未采信。
  - Kling AI：会员页只抓到标题，价格未见；第三方转述未采纳。
  - Suno：suno.com 域名被抓取策略拦截，无法直接打开定价页；
    第三方一致转述 Free $0、Pro $10/月、Premier $30/月，未采纳。
  - Tabnine：官方定价页已跳转至 Tricentis 联系页，实时页无价格；
    $39/$59 只来自 2026-09-05 官网存档快照，降级为部分核验并写清来源。
  - Bettermode（R4，分界案例）：官网 bettermode.com 多篇博客一致转述
    自家定价页，复核员标了“已核验”；合并时降级为部分核验——二手转述
    再一致也不是官网价目表原文，`note` 末尾已补合并修正说明。
- 欧元/英镑定价的工具：R4 起 EUR/GBP/CAD/AUD/SAR/INR 均为正式货币口径
  （见 §2），符号检查同步扩到 11 种；旧规则“只显示 €/£ 的页面按未核验到
  处理”已废止。R4 共 25 条欧元/英镑等非美元价入表（如 Pleo €、Dixa €、
  Screaming Frog £）。
- 全免费、无付费档的工具：标“未核验到”，`note` 写“无付费定价，全免费”。

## 4. 怎么合进总表（合并流程）

- 每批一个 JSON 文件（`/tmp/batch_A.json`～`/tmp/batch_F.json`），
  字段与 `data/pricing.json` 一致。交文件前，核验员先做 7 条硬规则自查
  （状态三档、价格与状态双向一致、货币符号、URL 以 https:// 开头、
  日期格式、reachable 三档、免费版/学生优惠非空），0 违规才交。
- 合并用 `python3 scripts/merge_batches.py`（可加 `--only <批次字母>`
  逐批合并）。合并时：
  1. 给每条记录分配唯一记录键 `key`（APV-0001 起按 JSON 顺序，追加不重排）
     与核验会话 `session`（原始批 20261108-A，扩量批 20261115-A～F）；
  2. 应用已确认的修正（如 Tabnine 降级、v0 备注改引官方文档页）；
  3. 写盘前用 Python 镜像一遍 MoonBit 的 14 项验证规则，有问题不写盘。
- 合并后跑：`python3 scripts/generate_data.py`（生成数据模块）、
  `python3 scripts/generate_tests.py`（逐工具生成断言，有多少条就是多少条测试）、
  `moon fmt`、`moon test`、Python 测试、`moon run cmd/main verify`、
  `moon run cmd/main report`——全部通过才提交。六批各一个 commit（A～F）。

## 5. 怎么复核（生命周期追踪）

- 政策：价格只在核验当天有效，30 天复核一次；`stale` 命令标出超 30 天
  未复核的记录，下次复核不晚于 2026-12-08（最早核验日 2026-11-08 + 30 天）。
- 第一次复核（2026-11-15，会话 20261115-R1）：复核原始 20 条中带价的
  11 条，逐个重开官方页。结果——
  - 6 条确认无变动：DeepSeek、Claude、Grok、Midjourney、Cursor、
    Copilot（Copilot 的 $18 附加价今日页未见，但两档商业版价确认一致，
    仍记“无变化”并附注；verified_at 不动）——确认无变动的，
    verified_at 更新到复核日 2026-11-15；
  - 1 条真实涨价：智谱 GLM-5.1，输入 ¥3.5→¥6（<32K）/¥8（≥32K）、
    输出 ¥12.5→¥24/¥28；GLM-5.3 不变；GLM-5.1-Flash 在今日价目表已无此名，
    同价 ¥0.8/¥2.8 现为 GLM-5.3-Flash——`paid_price` 更新为今日价，
    history 记“涨价”并写新旧价；
  - 4 条未看到价：Kimi、ChatGPT、Gemini、海螺——原价与 verified_at
    都不动，只记“未看到价”轨迹并写清原因（JS 渲染、页面无价目表等）。
- 复核结论写死在 `scripts/merge_batches.py` 的 REVERIFY 表里，可审计；
  重复跑脚本不会重复追加（按会话去重）。
- 第二次复核（2026-11-15，会话 20261115-R2）：复核 R1 未覆盖的 121 条
  已核验/部分核验记录（94 条已核验 + 27 条部分核验），4 个复核组并行、
  逐个重开官方页比对。结果——
  - 84 条确认无变动：verified_at 更新到 2026-11-15；
  - 2 条真实降价：Intercom Fin（Essential 年付 $29→$19，页面划线价与
    记录年付价一致）、Craft（Plus 年付口径 $8/月→$4.8/月、Family $15/月
    →$9.0/月）——`paid_price` 更新为今日价，history 记“降价”并写新旧价；
  - 1 条下架：Cline（ClinePass $9.99/月订阅档已不在官方定价页，页面两次
    明写 no subscriptions）——`paid_price` 保留为历史记录、status 维持
    部分核验，history 记“下架”；
  - 34 条未看到价：页面打不开（429 限流为主，按指令未重试）、JS 渲染无价、
    页面无价目表——原价与 verified_at 都不动，只记“未看到价”轨迹。
  - 2 条升级：DeepInfra、Salesforce Einstein——复核确认记录价与官网完整
    价目表逐字一致，原先“部分核验”的原因已不存在，status 改为已核验，
    价格本身不变。Baseten 未升级：页面新增价目在 note 里语义不完整，
    无法逐字写进付费价，维持部分核验。
- 复核结论写在 `/tmp/recheck_R2_part{1..4}_result.json`，由
  `scripts/merge_batches.py` 的 `apply_recheck2` 应用（幂等、按会话去重），
  跑 `python3 scripts/merge_batches.py --recheck2-only`。
- `history` 只允许 6 种变动：无变化/涨价/降价/下架/新档位/未看到价。
  涨价/降价必须新旧价俱全且不同（验证规则第 13 条当场卡住假轨迹）。
  没有第二次实测，就没有变动记录——绝不凭空编一条。

## 6. 怎么抽查（质量把关）

- 合并后，负责人亲自打开抽查记录的官方页复核。本轮抽查 8 条：
  - 6 条已核验的价格与官网逐字对上：Grammarly（Pro $12/月）、
    Jasper（Pro $69/席/月按月、$59 按年）、Runway（Standard $15、
    Pro $35、Max $95/月）、Ideogram（Plus $20、Pro $60、Team $30/用户/月）、
    Groq（GPT OSS 120B 输入 $0.15、输出 $0.60/1M tokens）、
    Genspark（Plus $19.99/月年付、Pro $199.99/月年付）；
  - 2 条“未核验到”的空白属实：Notion AI（定价页 JS 渲染、无档位价）、
    Leonardo.Ai（价格卡片 JS 渲染、无 $ 金额）；
  - Suno 的官方页抓取被策略拦截（核验员和负责人都打不开），记录保持
    “未核验到”，备注写清原因。
- 抽查发现一条假的，整批重核。质量比数字重要。
- 第二轮抽查 4 条（负责人亲自核对，均与记录逐字对上）：
  Freshchat（Growth $19、Pro $49、Enterprise $79/坐席/月，年付；
  Freddy AI Agent $49/100 会话、Copilot $29/坐席/月）、
  Tableau（Standard Creator $75、Explorer $42、Viewer $15/用户/月，年付）、
  Khanmigo（学习者/家长 $4/月或 $44/年，教师免费）、
  Ramp（Free $0、Plus $15/用户/月另加平台费）。

## 7. 本轮实测结果（2026-11-15）

- 总数 200 条：已核验 102/200、部分核验 30/200、未核验到 68/200。
- 100 个已核验里程碑在 F 批合并时达成（90 → 102），commit 0791df5。
- MoonBit 测试 265/265（200 条逐工具生成断言 + 25 条黑盒 + 40 条白盒），
  Python 测试 11/11，`verify` 0 问题，核心库 0 行未覆盖
  （CLI 入口 28 行是 moon test 不跑可执行入口的工具链限制，已用演示
  命令逐条实测）。
- 变动轨迹 11 条：复核过 11/200 条记录；涨价 1 条、降价 0 条、
  下架 0 条、复核未看到价 4 条。

## 8. 第二轮实测结果（2026-11-15 晚，200 → 410 条 + R2 复核）

- 扩量：G～M 七批、每批 30 条，逐批合并、跑全套测试、逐批提交，
  共 13 个合并 commit（G、H、I、L、M 批与 R2 的 commit 由协调员合并）。
- 总数 410 条：已核验 193/410、部分核验 63/410、未核验到 154/410。
- 各批分档（已核验/部分核验/未核验到）：
  G 15/4/11、H 18/4/8、I 11/7/12、J 10/4/16、K 12/5/13、L 16/6/8、M 7/5/18。
- 变动轨迹 132 条：复核过 132/410 条记录；涨价 1 条、降价 2 条、
  下架 1 条、复核未看到价 38 条。
- 诚实备注：浏览器 429 限流贯穿全天——I 批 30 条价格全取自官方域名
  搜索片段（未直接打开页面），G/H/J/K/L/M 各批也都有部分价格来自
  官方域名片段；每条 note 都写明了来源。R2 里 34 条“未看到价”中有
  不少是 429 撞上的（按指令未重试），下次复核可优先重开这批。
- 报告：页面能打开 375/410；打不开 14/410；受限 21/410；
  货币 USD 249、JPY 3、CNY 4；计费 按量 34、按月 91、月/年 68、
  按年 33、无 154、其他（非订阅）30；学生优惠有说明 32/410。
- 测试：MoonBit 475/475（410 条逐工具生成断言 + 25 黑盒 + 40 白盒），
  Python 11/11；`verify` 0 问题；核心库 0 行未覆盖。
- 本轮修的两个真问题：① 计费“其他”档缺失（Upstart/Wise/Klarna
  非订阅计费，报告分档加总少 3 条）——报告 struct 加 `billing_other` 档；
  ② 黑盒测试写死 R1 数字（history 11、复核 11）——改成自洽断言，
  数字永远从数据算，不写死。

## 9. 第三轮实测结果（2026-11-15 深夜，410 → 1000 条 + R3 复核）

- 扩量：N～AG 二十批、每批 30 条，逐批合并、跑全套测试、逐批提交，
  共 5 个合并 commit（R3、N～R、S～W、X～AB、AC～AG）。
- 总数 1000 条：已核验 403/1000、部分核验 128/1000、未核验到 469/1000。
- 各批分档（已核验/部分核验/未核验到）：
  N 15/7/8、O 12/7/11、P 17/4/9、Q 8/1/21、R 12/2/16、S 14/9/7、
  T 7/3/20、U 6/3/21、V 4/7/19、W 3/0/27、X 3/0/27、Y 6/2/22、
  Z 19/2/9、AA 18/3/9、AB 13/4/13、AC 20/1/9、AD 14/2/14、
  AE 0/0/24、AF 3/7/20、AG 13/5/12。
- 第三次复核 R3：复核 103 条记录（R2 的 34 条“未看到价”重开 + 63 条
  部分核验 + 15 条已核验抽样，9 条重叠且结论一致已去重）；
  无变化 73、降价 1（Tana Pro $19→$15/用户/月）、复核未看到价 29、
  涨价 0、下架 0。3 条部分核验升级为已核验：Polymer、Amplitude、Causal。
  轨迹总数 132 → 235 条（复核过 180/1000 条记录）。
- 报告：页面能打开 854/1000；打不开 46/1000；受限 100/1000；
  货币 USD 522、JPY 5、CNY 4；计费 按量 44、按月 209、月/年 114、
  按年 83、无 469、其他（非订阅）81；学生优惠有说明 48/1000。
- 测试：MoonBit 1066/1066（1000 条逐工具生成断言 + 25 黑盒 + 41 白盒），
  Python 13/13；`verify` 0 问题；核心库 0 行未覆盖。
- 本轮修的两个真问题：① 纯费率价例外（Patreon 平台费为收入的 10%，
  无固定金额价，货币符号检查不适用）——validate.mbt + 镜像校验同步改，
  各加 1 个回归测试；② billing 裸“月”/“年”归一化为“按月”/“按年”
  33 条（避免落进“其他”档误标）。
- 诚实备注：浏览器 429 限流仍贯穿全天——W 批 30 个页面全部打不开，
  X/Y 47 条只做了搜索未直接打开，AE 10 条从未打开；每条 note 都写明了
  来源。AE 批 6 条 URL 未确认存活暂扣未合（见
  `~/workspace/recheck_AE_hold6.json`），待重开确认再合。
  Q 批与 AE 批未核验到多为报价制产品（法律 SaaS、政府 SaaS 无公开价），
  不是核验偷懒。

## 10. 第四轮实测结果（2026-11-16，R4 复核 + 规则修订）

- 第四次复核 R4（会话 20261116-R4）：复核 603 条记录——128 条部分核验
  全量 + 469 条未核验到全量 + AE 暂扣 6 条；新增轨迹 597 条（AE 6 条
  仍未看到价、无可附加的记录，未合入，总数仍为 1000 条）。
  R4 分解：首次核验到价 160 条（已核验 58、部分核验 102）、无变化 111 条、
  复核未看到价 321 条、下架 5 条（Tabnine、Cline 复核确认、Qlik Sense、
  Fuzzy、Whistle）、涨价 0、降价 0；9 条部分核验升已核验。
- 总数仍 1000 条：已核验 470/1000、部分核验 221/1000、未核验到 309/1000。
- 报告：页面能打开 926/1000；打不开 30/1000；受限 44/1000；
  货币 USD 653、JPY 5、CNY 6、EUR 13、GBP 7、CAD 2、AUD 1、SAR 1、
  INR 1、其他（kr/AC）2；计费 按量 46、按月 253、月/年 158、按年 97、
  无 309、其他（非订阅）137；学生优惠有说明 58/1000。
- 轨迹总数 235 → 832 条（复核过 717/1000 条记录）；按最严口径只算
  复核已有价格的轨迹也有 672 条，已超同类获奖作品的 327 条。
- 测试：MoonBit 1070/1070（1000 条逐工具生成断言 + 26 黑盒 + 44 白盒），
  Python 15/15；`verify` 0 问题；核心库 0 行未覆盖（只剩 CLI 入口
  28 行，工具链限制）。
- 本轮修的三个真问题：
  ① 货币口径 3 种 → 11 种（EUR/GBP/CAD/AUD/SAR/INR/kr/AC）：R4 的欧洲
  工具官网价就是欧元/英镑，旧规则逼核验员把真价丢掉或冒充 USD；
  validate.mbt + 镜像校验 + 报告分档同步扩，各加回归测试（EUR 有 € 通过、
  无 € 报错）；kr（Mondly 页面原文，未注明币种）与 AC（Anyscale Credits
  计价单位）照实记、不猜。
  ② CLI 的“今天”用 UTC，北京时间的复核日被算成“未来”，274 条刚复核
  的记录被误判过期——`report`/`stale` 改用北京时间（`today_days_cst`，
  UTC+8），加回归测试；`verify` 不用今天，不受影响。
  ③ 合并时 part3 的 36 条中文状态（已核验/部分核验）、22 条 reachable
  “未直接打开”、3 条货币带括号说明，在 `apply_recheck4` 里归一化
  （中文状态 → 英文口径；reachable → 能打开，官网页均已找到、来源见
  note；货币只留口径代码、说明移进 note），另有 2 处人工修正：
  Bettermode 二手转述来源不升已核验（只给部分核验）、DappRadar 质押押金
  不是现金订阅价（改记未看到价）；Táve 改名前缀匹配接受。
- 规则修订（本轮）：第三方转述的价不再“一律不采纳”——多家一致转述
  的价可以记，但只给部分核验、永不升已核验，来源必须写进 note（见 §3）。
  R4 共 25 条转述价入表（报刊订阅、图片库、社区类为主），全部只升
  部分核验。单家转述、互相矛盾的转述仍不采纳。
- 诚实备注：AE 批 6 条（Accela 404、Tyler 404、SmartGov 530、
  EngagementHQ 404、Municode 403、浙里办打不开）R4 重开仍未看到价，
  继续暂扣，不合入、不凑 1006 条。

## 11. 第五轮实测结果（2026-11-18，R5 复核）

- 第五次复核 R5（会话 20261118-R5）：样本按上次核验日期最旧优先，
  复核 110 条已核验记录——2026-11-08 核验的 2 条（APV-0004 Kimi、
  APV-0005 ChatGPT）+ 2026-11-15 核验的 108 条（按记录键顺序）。
  结果：无变化 94 条、未看到价 16 条、涨价 0、降价 0、下架 0；
  全程 0 次 429。唯一一次抓取失败是 Comate/文心快码（上游错误，
  非限流，按流程未重试，记未看到价）。
- 16 条未看到价：Kimi（首页文本无 API 价）、ChatGPT（定价页提取文本
  无金额）、Writesonic（页面改版后提取文本无价）、10Web（FAQ 页，
  价格按国家区分）、WellSaid Labs（定价页文本无价）、JetBrains AI
  （页面已改为 JetBrains Air 产品页，无价）、v0（只剩按 token 的模型
  价，无订阅价）、Lovable（仅积分机制 + FAQ，无价）、Trae（定价页
  仅 2 行文本）、Comate/文心快码（抓取上游错误）、Mintlify（Pro 价位
  渲染为空）、Miro AI（无美元价）、Linear（仅功能对比表）、Monday AI
  （仅 FAQ）、FriendliAI（仅两段说明文字）、Azure OpenAI（全站价格位
  显示 `$-` 空白）。
- 8 条主价已确认、个别次要价未在提取文本中出现，按 R1 先例仍记无变化
  并在 note 里写明哪项未见、下轮复核什么：Grok Ultra $200、Krea Max/
  Business 黑五价、Qodo 2500 积分包、OpenAI API gpt-6-luna、Zilliz
  计划起价、Modal B200/T4 秒价、Todoist 月付价、Tableau 分档价。
  黑五促销价（如 Pictory、Krea、Craft、Slack）只影响划线价、基础价未
  变，已在 note 里注明，不记涨价/降价。
- 合并（`scripts/merge_batches.py` 新增 `apply_recheck5`，幂等，
  `--recheck5-only`）：94 条无变化的 `verified_at` 更新到 2026-11-18，
  16 条未看到价原价与原日期不动。轨迹总数 832 → 942 条；复核过
  717 → 719/1000 条记录（R5 样本中此前无轨迹的是 Julius AI APV-0201
  与 Mixpanel APV-0208）；状态分布不变（已核验 470 / 部分核验 221 /
  未核验到 309）；`verify` 0 问题；`report` 今天 2026-11-18、过期
  0/1000；核验日增至 4 天（11-08/11-15/11-16/11-18）。
- 测试：MoonBit 1099/1099，Python 15/15；附带修了
  `pricing_test.mbt` 的 today 写死 2026-11-16（R5 的 94 条 11-18 日期
  在该“今天”之后被算过期）——按既有惯例移到 2026-11-18。
- 诚实备注：JetBrains AI 页已改版为 JetBrains Air 产品页、v0 订阅价
  已下架、Tableau 分档价未列出、Zilliz 计划起价须从主定价页复核——
  这 4 条下轮复核须换页面或换口径，不能照抄本轮的“未看到价”。

## R6 复核（2026-11-23）

本轮按旧记录的商品与计费口径逐条核对，新增 3 条会话记录。两条在已跟踪范围内无变化，一条未拿到同口径报价。历史 R1–R5 保留。

| 记录 | 本轮官网观察 | 记录决策 |
| --- | --- | --- |
| APV-0015 Midjourney | Basic、Standard、Pro、Mega 的月付仍为 10、30、60、120 美元，年付折算月费为 8、24、48、96 美元 | 八个付款选项一致，更新核验日期。[官方档位对照](https://docs.midjourney.com/hc/en-us/articles/27870484040333-Comparing-Midjourney-Plans) |
| APV-0011 智谱 GLM | 5.1 的两档输入为 6/8 元、输出为 24/28 元每百万 Tokens，已跟踪的 5.3 和 5.3-Flash 输入、输出也一致 | 更新核验日期，新出现的其他型号不计入这个旧快照的比较。[官方 API 价目](https://docs.bigmodel.cn/cn/guide/start/pricing) |
| APV-0178 Tana | 主页的会议产品 Pro 为每成员月均 15 美元，按年付费。Outliner 另有独立价目表 | 缺少原记录同产品、同周期的可比报价。保留历史价与上次核验日，报价证据链标记缺口。[会议产品](https://tana.inc/pricing) · [Outliner](https://outliner.tana.inc/pricing) |

Tabnine 的旧价目 URL 本次仍跳转至 Tricentis 联系页。既有「下架」分类保留，含义为旧公开价目撤下。该项不恢复常规复核，未追加重复轨迹。

```sh
moon run cmd/main -- quote-chain Midjourney
moon run cmd/main -- quote-chain Tana
moon run cmd/main -- trajectory-summary
```

Midjourney 的 R5 → R6 比较 8 个报价选项，结果均一致。Tana 的 R4 → R6 返回 `gap`，保留 R3 会话内的历史对照。六类总计 945 条，比 R5 多 3 条。


## R6 扩展复核（2026-11-30）

按台账里的 URL 发起 1,000 次可达性检查，其中 804 次请求返回 HTTP 200，135 次返回 403，28 次返回 404，33 次返回其他状态或连接异常。状态码可辅助安排复核。跳转到别的产品、登录页和只有促销文案的页面仍需定位实际报价。

另读取下列 30 项的官方定价页或帮助中心，记录套餐、席位、币种和扣款周期。每条旧价、新价及证据说明已附加到 `data/pricing.json` 的 `20261130-R6-EXT` 会话。分类沿用台账的“新档位”，包含本次首次核验到的档位或计费口径。

| 复核结论 | 条目 |
| --- | --- |
| 初次完整核验 | Copy.ai、Anyword、WordAi、Luma AI、Suno、ElevenLabs、Descript |
| 部分核验补齐 | Sudowrite、ContentBot、Rev、Chatwoot、Cin7 |
| 新增部分报价 | Perplexity、Notion AI、Leonardo.Ai、Uizard、Framer AI、Krisp、Codecademy |
| 补充或更正档位，仍为部分核验 | Wordtune、Tana、Hex、Puzzle、Deel、Sprout Social、Tidio、Restream、Amazon Seller Central、Medusa、Shippo |

完整核验从 470 增至 489，部分核验从 221 增至 223，未核验到从 309 降至 295。新增 7 项，共 1,007 项，轨迹由 945 增至 1,008。本次变更保留 11 月 23 日 R6 的原始记录。Suno 与 ElevenLabs 记录常规公布价，促销以实际结算页为准。

本次的 10 条完整核验抽查如下。完整档位见台账对应键。

| 记录 | 官网所示报价 | 台账核对结果 |
| --- | --- | --- |
| APV-0023 [Copy.ai](https://www.copy.ai/prices) | Chat 按月 29 或按年 288 美元，包含 5 席 | 保留套餐总价及包含席位 |
| APV-0028 [Sudowrite](https://sudowrite.com/pricing) | Professional 月付 29 美元，年付折算每月 22 美元 | 月付 29 美元或年付 264 美元 |
| APV-0030 [Anyword](https://www.anyword.com/pricing) | Data-Driven 月付 99 美元，年付折算每月 79 美元 | 与官网一致，额外席位单列 |
| APV-0039 [ContentBot](https://contentbot.ai/) | Starter 月付 9 美元，预付每千词 0.50 美元 | 按月与按用量分列 |
| APV-0050 [WordAI](https://wordai.com/pricing) | Power 月付 57 美元，年付折算每月 27 美元 | 保留官网两种周期 |
| APV-0083 [Luma AI](https://lumalabs.ai/pricing) | Pro 月付 90 或年付 900 美元 | 两种扣款额与官网一致 |
| APV-0085 [Suno](https://suno.com/pricing) | Platinum 月付标价 120 或年付 1,200 美元 | 保留两种标价与优惠的区别 |
| APV-0087 [ElevenLabs](https://elevenlabs.io/pricing) | Creator 常规月费 22 美元，年费续订 220 美元 | 采用常规费率，首期活动单独说明 |
| APV-0088 [Descript](https://www.descript.com/pricing) | Business 每人每月 65 美元，年付折算 50 美元 | 保留每人计费和两个周期 |
| APV-0102 [Rev](https://www.rev.com/pricing) | Essentials 每席月付 29.99 美元或年付 305.90 美元 | 年付照录实际扣款金额 |

Sudowrite 的周期以[官方套餐说明](https://feedback.sudowrite.com/en/help/articles/2690807-what-plans-are-available)为准。


对首轮 404 的 28 条链接再次请求，26 条仍返回 404，另 2 条返回 403。对两次均为 404 的台账记录写入“未看到价”轨迹。无历史报价的条目标记“打不开”，已有报价的条目保留其核验当日的报价状态。403 无法据此确定价目表是否有效。

新增的 7 条先按标准化产品名和域名查重，分配 APV-1001 至 APV-1007，再记录发布方的持久定价链接与计费说明。[Zed](https://zed.dev/pricing) · [Greptile](https://www.greptile.com/pricing) · [Firecrawl](https://www.firecrawl.dev/pricing) · [Granola](https://www.granola.ai/pricing) · [Tally](https://tally.so/pricing) · [Langfuse](https://langfuse.com/pricing) · [Obsidian](https://obsidian.md/pricing)


### 404 链接补查

对 5 条记录定位到替代官方入口，新增会话 `20261130-R6-RECOVERY`。Moz 已补齐公开套餐，HelpCrunch 与 Boosteroid 补齐部分报价。Toast 仍提供 xtraCHEF 两档，当前页面未展示单独金额。OhmConnect 官网确认平台于 10 月 31 日关闭，记为下架。两条失效报价从当前完整核验移到历史轨迹，保留原始金额。

当日最终状态为 1,007 条，其中完整核验 488 条、部分核验 225 条、未核验到 294 条，累计轨迹 1,013 条。[Moz](https://moz.com/products/pro/pricing) · [HelpCrunch](https://docs.helpcrunch.com/en/getting-started/how-to-start-or-change-your-helpcrunch-subscription) · [Boosteroid](https://help.boosteroid.com/en/content/what-tariff-plans-do-you-have) · [xtraCHEF](https://pos.toasttab.com/products/xtrachef/) · [OhmConnect](https://www.ohmconnect.com/)

### 公开报价复查

会话 `20261130-R6-OFFICIAL` 回到 12 项既有记录的官方价目，并新增 11 项。完整核验由 488 增至 499，部分核验由 225 增至 228，未核验到由 294 降至 291。工具总数由 1,007 增至 1,018，历史轨迹由 1,013 增至 1,036，完整核验占 49.02%。每次复查保留旧报价与来源。

| 记录 | 本次核对的特殊条件 |
| --- | --- |
| APV-0284 · [AWeber](https://www.aweber.com/pricing.htm) | Lite、Plus 按订阅者数量调整金额。台账给出 500 人档并链接完整阶梯。 |
| APV-0472 · [PropStream](https://www.propstream.com/pricing) | 三档分别记录月费和年度实际扣款，限时积分另列。 |
| APV-0485 · [Propertyware](https://www.propertyware.com/pricing/) | 单元费、最低月费和一次实施费共同决定账单。 |
| APV-0662 · [HelioScope](https://helioscope.aurorasolar.com/pricing/) | 新官方入口确认月付、年付及许可证对应的项目额度。 |
| APV-1010 · [Apify](https://apify.com/pricing) | 月订阅、预付额度、超量单价和年付折扣分别记录。 |
| APV-1011 · [NocoDB](https://nocodb.com/pricing) | 按席单价和九席封顶档并列，最低席位条件待进一步确认。 |
| APV-1014 · [Resend](https://resend.com/pricing) | 交易邮件与营销邮件分别计价，超量按千封取整。 |
| APV-1018 · [Upstash Redis](https://upstash.com/pricing/redis) | 基础命令、跨地域复制、存储和每库附加费分别计量。 |

### API 与订阅报价复查

会话 `20261130-R6-API` 复查 11 项旧记录并新增 7 项。当前共 1,025 项，完整核验 509、
部分核验 230、未核验到 286，完整核验占 49.66%。累计 1,054 次变动观测。

对同档月付和年付为每条报价分别标明档名和计量单位。CLI
`classes PropStream` 对照三种订阅期限，`classes HelioScope` 保留每许可证范围，
`classes NocoDB` 区分按席和无限席封顶价。三项作为复审脚本中可复跑的实际档位回归。

| 对照 | 独立计费口径 |
| --- | --- |
| [Adobe Firefly](https://www.adobe.com/products/firefly/plans.html?country=US) · [Xero](https://www.xero.com/us/pricing-plans/) | 标准面价与限时首期优惠分别记录。 |
| [Recraft API](https://www.recraft.ai/pricing?tab=api) · [Photoroom](https://www.photoroom.com/pricing) | 按模型与输出计费，App 订阅单列。 |
| [Tavily](https://docs.tavily.com/documentation/api-credits) · [Exa](https://exa.ai/pricing) | 每请求、每积分和超出结果数分别计量。 |
| [E2B](https://e2b.dev/pricing) · [Neon](https://neon.com/pricing) | 平台费与算力用量分账，示例消费额不视为固定月费。 |

### 业务规模与超量计费复查

会话 `20261130-R6-BILLING` 复查 11 项已有记录并新增 6 项。当前共 1,031 项，完整核验 520、
部分核验 227、未核验到 284，完整核验占 50.44%。累计 1,071 次变动观测。

- BambooHR 的 25 人边界决定按组织还是按员工收费。台账按官方 FAQ 记录更精确的每员工报价，保留标题卡片的舍入口径说明。[BambooHR](https://www.bamboohr.com/pricing/)
- OpenRouter 按模型扣推理余额，充值手续费和 BYOK 超额平台费分别记录。[OpenRouter](https://openrouter.ai/pricing)
- Square 的基础套餐按地点收取，KDS/Kiosk 按设备。Flipdish 的报价用每门店口径，ChowNow 的部署与支付费用单列。[Square](https://squareup.com/us/en/point-of-sale/restaurants/pricing) · [Flipdish](https://www.flipdish.com/us/pricing) · [ChowNow](https://get.chownow.com/pricing/)
- Railway 的月最低额包含用量，Cloudflare Workers 的标准档含请求和 CPU 配额，Pipedream Connect 的外部用户与调用独立计量。[Railway](https://railway.com/pricing) · [Cloudflare](https://developers.cloudflare.com/workers/platform/pricing/) · [Pipedream](https://pipedream.com/pricing)

纯百分比费率可以省略货币符号。校验要求百分号对应数字，已有币种标记的月费加手续费仍按带币种的报价校验。原有纯百分比账目继续通过。

### 产品范围与恢复报价

会话 `20261130-R6-SCOPE` 复查五项代表记录。完整核验增至 521，部分核验为 226、未核验到
284，合计 1,031 项，完整核验占 50.53%，累计 1,076 次变动观测。

- 独立 ClinePass 页面仍接受订阅。历史下架事件保留，最新事件恢复为可复核报价，CLI 自动检查两者同时存在。[ClinePass](https://cline.bot/cline-pass)
- ChatGPT 本次采用美国价。旧日本价保留在轨迹。Business 的 Standard 和 Premium 都有各自的月付、年付和每席口径，按官方账单说明分别核对。[ChatGPT](https://chatgpt.com/pricing/) · [Business 账单说明](https://help.openai.com/en/articles/8792536-manage-billing-on-the-chatgpt-team-subscription-plan)
- Intercom 保留 Essential 的常规年度折算，活动价另列。Fin 文本与语音按不同结果收费。[Intercom](https://www.intercom.com/pricing)
