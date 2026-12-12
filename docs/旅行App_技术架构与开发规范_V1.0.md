# AI 智能旅行 App｜技术架构与开发规范 V1.0

- 日期：2026-12-11
- 产品范围：国内旅行，个人及受邀好友使用；无会员、支付、广告及票务交易。
- 基线：`旅行App产品需求文档_V1.0.md`、`旅行App_UI规范文档_V1.0.md`、本轮 iOS First 选型及 Java 17 约束。
- 文档性质：开发设计基线，非已完成代码或测试报告。产品名称尚未最终确认，工程暂用 `trip-app`。
- 与 PRD 差异：由 PWA 优先改为 iOS 原生优先；前台定位、手动打卡仍为 P0，后台围栏及实时活动为后续验证能力；Java 固定 17。其余功能范围及验收要求保留。

## 1. 架构决策与范围

| 编号 | 决策 | 原因及边界 |
|---|---|---|
| ADR-01 | iOS First，SwiftUI + UIKit | 优先保证地图手势、相册、录音、通知和生命周期体验。Android 与 Web 不进入首期关键路径。 |
| ADR-02 | iOS 17+；Swift 6 语言模式 | 支持 Observation、SwiftData；第三方 SDK 并发兼容性须验证；更高系统 API 以 availability 隔离。 |
| ADR-03 | Java 17 + Spring Boot 4.1.x | 不要求 Java 21，采用 Spring Boot 支持的稳定补丁；初始化时验证 Java 17 构建、测试与运行。 |
| ADR-04 | Spring MVC + SSE + 数据库任务队列 | 普通请求短事务，AI 任务独立有界线程池；不让慢模型阻塞业务请求。 |
| ADR-05 | 模块化单体 + Maven 多模块 | 一个部署单元，按领域管理依赖；暂不引入微服务、MQ、ES、K8s。 |
| ADR-06 | MySQL 8.4 + Flyway + MyBatis-Plus | 持久业务数据、审计、版本、任务；Redis 只做限流、短期业务缓存与辅助同步，不承担最终一致性。 |
| ADR-07 | 高德 iOS 地图 SDK + 后端 Web API | SDK 负责可视化，CoreLocation 负责原生定位，服务端负责地理校验和路线计算。 |
| ADR-08 | 模型适配层 + 约束规划器 | 模型负责理解、建议和编排；实际交通、地理、预算与可行性由程序校验。 |
| ADR-09 | 私有 S3 兼容对象存储 | 客户端直传，元数据校验后确认；对象生命周期与业务记录关联。 |
| ADR-10 | 结构化契约优先 | OpenAPI、JSON Schema、SSE 事件和枚举统一；业务页面不解析自由文本当作路线。 |

### 1.1 技术栈清单

| 层级 | 技术 | 用法 |
|---|---|---|
| iOS | Swift 6 / SwiftUI / UIKit | 主页面、独立设计系统、复杂地图 SDK 容器 |
| iOS 状态 | Observation、@Observable、@MainActor | ViewModel 管理页面状态，服务 actor 隔离并发写入 |
| 导航 | NavigationStack + 自定义 TabBar/Sheet | 保留原生返回、键盘、安全区行为 |
| 网络 | URLSession、Codable、async/await | API、刷新令牌、SSE；后台上传独立 session |
| 本地库 | SwiftData | 行程快照、离线操作、草稿、媒体任务；不充当服务端权威数据 |
| 图片 | Nuke 或 Kingfisher（二选一，PoC 后确定） | 私有图片缓存、预取、缩略图；退出登录清理对应账号缓存 |
| 原生框架 | CoreLocation、Speech、AVFoundation、PhotosUI、PhotoKit、ImageIO、UserNotifications | 分功能申请权限、定位、语音、相册、EXIF、通知 |
| 后续原生能力 | WidgetKit、ActivityKit、App Intents | 锁屏、灵动岛、快捷指令；不作为后台定位引擎 |
| 依赖 | SPM 优先 | 高德 SDK 若不提供兼容 SPM 包，按官方 XCFramework / CocoaPods 方式集成并锁版本 |
| 后端 | Java 17、Spring Boot 4.1.x、Maven Wrapper | MVC、Validation、Actuator、Spring Security |
| ORM | MyBatis-Plus Boot 4 starter | 使用 `mybatis-plus-spring-boot4-starter`；分页等插件按实际版本配置 |
| AI | 模型 HTTP Adapter；可选 Spring AI 2.0.x | Spring AI 2.0.x 支持 Boot 4.0/4.1，非所有模型都支持原生 JSON Schema |
| JSON | Spring Boot 管理的 JSON 序列化组件 + Schema 校验库 | 注意 Boot 4 依赖变化，不盲目混用 Jackson 主版本 |
| 存储 | MySQL 8.4 LTS、Redis、S3 SDK | SQL、缓存、签名上传；Flyway MySQL 模块单独验证 |
| 空间计算 | JTS、MySQL Spatial | 候选预筛及空间查询；经纬度、坐标系和距离单位明确 |
| 测试 | JUnit 5、Testcontainers、HTTP stub、XCTest/XCUITest | 真实 MySQL 集成测试、外部服务模拟、iOS 真机验收 |
| 部署 | Docker Compose、Nginx、GitHub Actions | 单节点起步，持续集成、签名分发、备份恢复 |

**依赖版本策略**：不声明未验证的具体补丁版本。W01 生成 `dependency-lock.md`、POM 管理表、Package.resolved、SDK 版本与隐私清单。JDK 构建工具链与容器均使用 17，`maven.compiler.release=17`；禁止 Java 21 专属 API（如虚拟线程）。如某个 Spring AI 模型适配器与选定 BOM 冲突，优先使用直接 HTTP 适配器，不为了 AI SDK 升级 JDK。不得使用 snapshot 作为生产基线。Springdoc、Flyway、MP、S3 SDK 与 Security 需通过同一 BOM 下的启动测试。

## 2. 系统结构

```mermaid
flowchart TB
  I[iOS App: SwiftUI + UIKit] -->|HTTPS REST/SSE| N[Nginx]
  N --> B[Spring Boot 业务 API]
  I --> M[高德 iOS 地图 SDK]
  I -->|短期签名上传| O[私有对象存储]
  I --> L[SwiftData 本地库]
  B --> A[Auth / User / Preference]
  B --> T[Trip / Booking / Execution]
  B --> F[Checkin / Media / Footprint]
  B --> J[Planning Job / Worker]
  J --> P[Intent / Candidate / Validator / Composer]
  P --> AI[模型及联网检索适配器]
  P --> MAP[高德 Web API / 授权交通参考]
  A --> DB[(MySQL)]
  T --> DB
  F --> DB
  J --> DB
  B --> R[(Redis)]
  F --> O
```

- `trip` 是正式计划的唯一写入者；`planning` 仅生成候选与变更提案。模型不访问数据库、文件系统、任意 URL 或用户凭证。
- 客户端不保存服务端模型 Key、Web 服务地图 Key、对象存储长期密钥。地图客户端 Key 单独按 Bundle ID 限制。
- 首期单服务、单实例 worker；设计任务领取租约以允许未来扩容，不部署集群。外部调用不在 SQL 事务内执行。
- 正式计划与执行记录分离；所有 AI 草稿可丢弃，不影响已保存行程。

## 3. 仓库与代码组织

```text
trip-app/
├── apps/
│   ├── ios/
│   │   ├── TripApp.xcodeproj
│   │   ├── App/                 # 生命周期、根路由、依赖注入
│   │   ├── DesignSystem/        # Tokens、通用控件、AI 动效、排版
│   │   ├── Core/                # Network/Storage/Location/Map/Speech/Media
│   │   ├── Domain/              # DTO 映射、实体、协议、用例
│   │   ├── Features/            # Auth/Home/AIChat/Route/Trip/City/Travel/Album
│   │   ├── Resources/           # SVG、图片、文案、隐私清单
│   │   ├── TripAppTests/
│   │   ├── TripAppUITests/
│   │   └── WidgetExtension/      # P2，可不在首期创建 target
│   └── web/                     # P1 分享访问；Vue3 + TS + shadcn-vue（可选）
├── server/
│   ├── pom.xml                  # BOM、Java 17、插件版本
│   ├── trip-common/             # R、PageResult、错误码、ID、时间等无业务依赖
│   ├── trip-infrastructure/      # 外部模型、地图、存储等适配器
│   ├── trip-auth/               # 登录、会话、邀请码、用户偏好
│   ├── trip-planning/           # 会话、意图、候选、任务、校验
│   ├── trip-itinerary/          # 行程、版本、城市日程、预订、执行
│   ├── trip-memory/             # 打卡、图片、足迹
│   ├── trip-collaboration/      # P1 成员/邀请/离线同步
│   └── trip-bootstrap/          # 启动、配置、Flyway、装配
├── contracts/
│   ├── openapi.yaml
│   ├── schemas/                # intent/plan/city-plan/change/event
│   └── fixtures/               # 合成测试数据（无真实隐私）
├── docs/                       # PRD、UI、技术、排期、ADR、测试记录
├── deploy/                     # Compose、Nginx、备份脚本、env 示例
└── .github/workflows/           # server-ci / ios-ci / ios-release
```

模块内部建议 `controller / service / domain / repository / mapper / vo / convert / config`，复杂模块单独设 `application` 与 `domain`；不为每个 CRUD 硬套 DDD。模块交互通过公共接口或应用层调用，不跨模块直接操作对方 Mapper；`common` 不引用任何业务模块。基础设施实现业务所定义的 port，由 bootstrap 装配；为避免 Maven 循环，port 可单独抽取契约包，或由基础设施依赖 domain，domain 不依赖实现。前端与后端共享协议，不共享运行时代码。

## 4. iOS 工程详细设计

### 4.1 页面与职责（对应 PRD UI 编号）

| 页面 | Feature / ViewModel | 数据与状态 |
|---|---|---|
| UI-01 首页 | Home / HomeVM | 草稿、进行中旅行、AI 语音入口 |
| UI-02 会话 | AIChat / ChatVM | 会话消息、意图版本、任务事件、取消与重连 |
| UI-03~05 方案/比较/详情 | RoutePlanning / PlanListVM、PlanDetailVM | 候选列表、地图节点、交通分段与差异 |
| UI-06~07 行程/总览 | Trip / TripListVM、TripDetailVM | 生命周期、当前版本、编辑入口 |
| UI-08 城市攻略 | CityGuide / CityPlanVM | 日期、景点、酒店片区、局部排序 |
| UI-09 交通住宿 | Booking / BookingVM | 外跳、手工预订、锁定约束 |
| UI-10 旅行模式 | TravelTracking / TravelVM | 当天、下一站、前台到达、导航 |
| UI-11 变更预览 | TripChange / ChangeVM | 原/新版本差异、冲突、应用或撤销 |
| UI-12 打卡 | CheckIn / CheckinVM | 地点、照片、时间、来源、确认与撤销 |
| UI-13 足迹 | Footprint / FootprintVM | 城市聚合、筛选、地图联动 |
| UI-14 相册 | Album / AlbumVM | 导入、EXIF、上传队列、图片浏览 |
| UI-15/16/18 协作/清单/离线 | Share / Checklist / Offline | P1 角色、同步队列、离线数据 |
| UI-17/19 设置/维护 | Profile / Admin | 账号、权限、偏好、额度；维护页可先简化为受保护的管理接口及简洁页面 |

### 4.2 状态与并发

- `View` 负责渲染及动作转发；`@MainActor @Observable final class XxxViewModel` 负责 UI 状态、任务取消、错误映射；Repository 负责网络/本地读写；原生服务以协议注入，Preview/Test 使用 Fake。
- 通用 `LoadState` 支持 idle/loading/content/empty/error；部分成功用内容与局部错误组合，不覆盖已有内容。聊天状态独立于全局请求 loading。
- `AuthSessionActor` 合并并发 token refresh；`SSEClient` 使用单连接任务和事件游标，退出页面可断开但不自动取消服务端规划。媒体上传队列用 actor 串行更新本地任务。
- `NavigationStack` 用强类型 route（tripId、planId 等），四个 Tab 各自维护导航路径。Deep Link 先检查登录及权限，再进入页面。
- 业务模型时间用 Date + 显式时区；未确认日期用 LocalDate 字符串和 nullable 字段，不能用当前日期补默认值。所有服务端长整型 ID 传字符串。
- Swift 6 下把 ObjC SDK 的 delegate、非 Sendable 对象限制在 MainActor；不全局关闭严格并发检查。

### 4.3 自建设计系统（UI 规范强制项）

使用 `DesignSystem/Tokens` 的 Color、Typography、Spacing、Radius、Shadow、Motion、ZIndex、Layout；统一 16pt 正文（对应 Web 设计的 16px 基线，iOS 使用逻辑点而非物理像素），18pt 卡片标题、22pt 区块标题、28pt 页面标题；动态字体放大不裁剪关键内容。基准宽度 390pt，兼容 320/360/375/390/430pt、横屏与 iPad 合理宽度。交互区域至少 44×44pt，适当适配 Reduce Motion 和 VoiceOver。

| 组件 | 最低接口与行为 |
|---|---|
| AppButton | variant、size、loading、disabled、action；支持主/次/轻/危险/AI；加载态阻止重复点击 |
| AppInput/AppTextArea/AppSearchInput | binding、placeholder、label、error、focus、clear、keyboardType；白底无硬边框、轻阴影，焦点和错误清晰 |
| AppSelect/AppDatePicker | label、value、options、onSelect；自定义触发器与 Sheet，支持搜索、空列表 |
| AppCheckbox/AppRadio/AppSwitch | binding、label、disabled；自定义绘制并保留选中语义和可访问性 |
| AppCard/AppSection/AppText | variant、padding、alignment；统一排版及内容层级，不强制所有区块卡片化 |
| AppTag/AppTabs/AppSegmented | 业务语义色与文本，选中态可识别；推荐地点不能只靠颜色区分 |
| AppHeader/AppScaffold/AppTabBar | safeArea、滚动、键盘与吸底区域；系统返回手势保留 |
| AppSheet/AppDialog/AppToast | 清晰操作、取消、焦点和无障碍；避免多层弹窗和遮挡地图 |
| AppEmpty/AppLoading/AppError | 按上下文提供行动；错误信息用户化，不展示堆栈或系统术语 |
| AIVoiceButton/AIGlowBorder/AIGradientBackground/AIWaveform | idle/listening/transcribing/planning/error；渐变散光、真实音量、取消、低动效替代 |
| RouteCard/RouteTimeline/CityCard/SpotCard/HotelCard/PhotoCard | 业务组合组件，依赖基础组件；统一地点来源、预算未知、交通状态 |

- 不允许业务页面裸用系统默认控件外观。可在封装内部使用 Button、TextField、Toggle 等原生语义和行为；系统权限弹窗、键盘、相册授权界面等由 iOS 管理，不试图仿造或替换。不能因禁止系统外观而损害辅助功能。
- 禁止小字堆叠、开发/系统解释性文案；正常正文 16pt；仅时间、来源等短辅助信息可用 14pt（特别局部可 13pt），不得降低对比度或隐藏必要风险。
- AI 区使用 UI 规范的晴空蓝、薄荷青绿、柔和紫渐变；常规页面白底浅阴影；使用带许可证的 SVG/插画，保存作者、来源、许可，不批量套用 icon+彩色圆角背景。复杂 SVG 若 Asset Catalog 不兼容，转换为矢量 PDF 或采用经验证的渲染器。
- W02~03 先做组件目录与真实页面样例，之后业务开发不得绕开设计系统。组件截图测试包含长中文、动态字体、暗色模式策略（首期可固定浅色但应明确）、禁用/错误/加载状态。

### 4.4 网络、生命周期与本地数据

- `APIClient` 支持 GET/POST/PATCH/DELETE、统一 R 解码、分页、取消、HTTP 状态与业务错误区分。401 最多刷新一次并重放安全请求；写操作须携带幂等键才自动重试。429/503 退避，用户主动重试优先。
- SwiftData 保存 `LocalTripSnapshot`、`LocalDraft`、`LocalMutation`、`LocalUploadTask`、`LocalJobCursor`。按 userId 隔离；应用升级定义迁移计划，失败时保留未同步草稿并提示恢复，不直接清库。
- 前台恢复时检查会话有效性、当前版本和任务终态；网络失败先显示已有本地数据，不出现无限首屏加载。P0 本地缓存与草稿恢复，P1 完整离线包/冲突同步。
- 后台 `URLSession` 上传使用持久文件 URL 和任务标识；签名 URL 过期重新申请，不能无限重传。iOS 强制退出或系统限制可能中止后台工作，恢复后补偿。

## 5. 服务端领域模块与业务服务

现有服务端按业务模块组织，并在每个模块内落实 Spring MVC 分层。Controller 负责参数绑定、鉴权主体、HTTP 状态、缓存头及 JSON 或 SSE 响应。Service 负责用例编排、资源所有权、业务校验和事务。Repository 与 Mapper 负责 SQL、数据库行映射及持久化序列化，外部交通和模型通过现有适配器接入。

规划任务的租约、取消、候选落库和事件记录由 `PlanningJobs` 管理事务，`PlanningRepository` 执行 SQL。意图版本、消息一致性和确认回放由 `IntentSnapshots` 保持，`IntentRepository` 负责快照持久化。`MvcArchitectureTest` 检查 Controller 的业务依赖以及持久化客户端的层级。客户端继续使用原有 HTTP 路径、响应结构和 SSE 事件。

| 模块 | 服务/职责 | 依赖与边界 |
|---|---|---|
| auth | LoginService、TokenService、InviteService | 用户、登录限流、刷新会话、注销；注册邀请码与行程邀请分别管理 |
| user | PreferenceService、AccountService | 用户常用城市、交通与兴趣、隐私开关、数据导出删除 |
| conversation | ConversationService、IntentService | 消息、结构化意图及字段来源，不直接写正式行程 |
| planning | PlanningJobService、CandidateService、RouteOptimizer、ConstraintValidator | 读取意图、外部数据；产出候选与变更，不更新正式版本 |
| itinerary | TripService、VersionService、CityPlanService、ChangeService | 正式版本唯一写入入口、原子变更、回退及复制 |
| booking | BookingService | 手工确认预订、价格与日期锁定；不对接交易支付 |
| execution | TravelService、ArrivalService | 开始/暂停/结束、日程执行、到达确认、去重 |
| memory | CheckinService、PhotoService、FootprintService | 真实到访、私有照片与统计、撤销 |
| collaboration | TripMemberService、SyncService（P1） | 角色、共享、离线操作及冲突 |
| infrastructure | ModelGateway、MapGateway、SearchGateway、ObjectStoreGateway | 适配、超时、限流、数据许可、供应商响应映射 |

`R<T>` 使用统一 `code/message/data/requestId`，成功 `code=0`。`PageResult<T>` 使用 `list/total`；相册与消息大列表使用 cursor/limit/nextCursor，禁止无限制全量。控制器 Bean Validation，业务异常经全局处理器转换；Mapper 不返回给客户端 DO。时间采用 UTC 保存瞬时值（DATETIME(3) + 连接 UTC 约定），旅行日期、当地时间和 IANA 时区单独存储。金额用 DECIMAL 与币种，Java BigDecimal，JSON 传字符串。

## 6. 数据库详细设计

### 6.1 建模策略

MySQL InnoDB、utf8mb4；表名 snake_case，主键 BIGINT，外部 JSON 一律字符串 ID；公共字段 `created_at`,`updated_at`，需要审计时 `created_by`,`updated_by`。版本表不可变，真正删除或软删除按隐私和恢复策略区分；媒体和账号删除须有物理清理流程。所有外键关系在迁移中明确，核心使用数据库外键或等价事务约束，不依赖前端。下面为逻辑字段与索引规范，完整 DDL 由 W02 迁移评审落地。

### 6.2 表清单及索引

| 表 | 核心字段（省略通用审计字段） | 约束/索引 |
|---|---|---|
| sys_user | id, username, password_hash, status, display_name | unique username |
| user_preference | user_id, home_city, budget_pref, transport_pref, interests_json, privacy_json | unique user_id |
| auth_invite | id, code_hash, expires_at, max_uses, used_count, revoked_at | unique code_hash；原子领取 |
| auth_session | id, user_id, refresh_hash, family_id, expires_at, revoked_at | unique refresh_hash；user_id+status（按 revoked_at） |
| ai_conversation | id, owner_id, title, archived_at | owner_id+updated_at |
| ai_message | id, conversation_id, role, content, client_message_id | unique conversation_id+client_message_id（非空时）；按 id 分页 |
| intent_snapshot | id, conversation_id, version_no, payload_json, schema_version | unique conversation_id+version_no |
| planning_job | id, owner_id, kind, intent_id, trip_id, base_version, state, stage, attempt, lease_until, lease_token, run_after, cancel_requested, idempotency_key | unique owner_id+kind+idempotency_key；state+run_after+lease_until |
| planning_event | job_id, seq, event_type, payload_json, created_at | unique job_id+seq；顺序重放 |
| plan_candidate | id, job_id, strategy, validation_state, payload_json, score_json, expires_at | job_id+strategy；候选不等于正式行程 |
| trip | id, owner_id, title, state, timezone, current_version, start_date, end_date | owner_id+state+updated_at；current_version 指版本号 |
| trip_version | id, trip_id, version_no, base_version_no, reason, actor_id, snapshot_hash | unique trip_id+version_no；不可修改 |
| city_stop | id, trip_version_id, node_key, seq, city_code, display_name, role, source, required, arrival_at, departure_at, coord_ref | unique version+node_key；unique version+seq |
| transport_leg | id, trip_version_id, leg_key, from_node_key, to_node_key, mode, departure_at, arrival_at, duration_min, price_min, price_max, verification, geometry_type | unique version+leg_key；from/to 必须属于同版本 |
| day_plan | id, trip_version_id, node_key, local_date, available_from, available_to | unique version+node_key+local_date |
| plan_item | id, day_plan_id, item_key, seq, type, title, place_ref, starts_at, ends_at, locked, optional | unique day_plan_id+seq；版本内 item_key 唯一由事务校验 |
| booking | id, trip_id, stable_ref, type, status, locked, start_at, end_at, amount, currency, private_note, attachment_id | trip_id+status；稳定关联不得随版本消失 |
| change_proposal | id, trip_id, base_version_no, job_id, patch_json, diff_json, conflicts_json, state, expires_at | trip_id+state；应用时版本 CAS |
| trip_item_execution | trip_id, item_key, state, arrived_at, completed_at, revision | unique trip_id+item_key；不依赖版本表删除 |
| arrival_event | id, user_id, trip_id, target_key, arrival_cycle_id, confidence, state | unique user_id+trip_id+target_key+arrival_cycle_id |
| checkin | id, user_id, trip_id(nullable), place_key, city_code, visit_at, visit_local_date, time_quality, source, visibility, state, client_op_id | unique user_id+client_op_id；user_id+city_code+state+visit_at |
| photo | id, owner_id, trip_id(nullable), original_object_key, display_object_key, thumb_object_key, sha256, taken_at, time_quality, state, visibility | owner_id+sha256（索引非全局去重）；owner_id+state+created_at |
| checkin_photo | checkin_id, photo_id, seq | unique checkin_id+photo_id |
| media_upload | id, owner_id, object_key, state, expires_at, expected_size, checksum, client_op_id | unique owner_id+client_op_id；state+expires_at |
| trip_member | trip_id, user_id, role, revoked_at | unique trip_id+user_id |
| trip_invitation | id, trip_id, token_hash, role, expires_at, used_at, revoked_at | unique token_hash；P1 |
| checklist_item | id, trip_id, title, completed, revision | trip_id+seq（实现时增加 seq）；P1 |
| expense | id, trip_id, payer_id, amount, currency, category, occurred_at | trip_id+occurred_at；P1 |
| sync_operation | user_id, client_op_id, request_hash, result_ref, state | unique user_id+client_op_id；P1 |
| evidence | id, provider, source_url, checked_at, verification, allowed_until, subject_ref | subject_ref+checked_at；仅许可允许字段 |
| audit_event | id, actor_id, aggregate_id, action, metadata_redacted, created_at | aggregate_id+created_at；不记录敏感内容 |
| usage_daily | user_id, date, service, model, calls, input_tokens, output_tokens, estimated_cost | unique user_id+date+service+model |

地点引用保存用户提供、官方可复用或供应商许可允许的字段；`coordinate_ref` 必含 `crs/source`，精确私人位置按最小必要保存。第三方禁止落库字段不写入快照、日志、任务 JSON 或备份。许可无法满足时持久化用户自有地点名/选择及业务事实，展示时重新查询。

### 6.3 ER 与版本策略

```mermaid
erDiagram
  SYS_USER ||--o{ AI_CONVERSATION : owns
  AI_CONVERSATION ||--o{ INTENT_SNAPSHOT : has
  INTENT_SNAPSHOT ||--o{ PLANNING_JOB : triggers
  PLANNING_JOB ||--o{ PLAN_CANDIDATE : produces
  SYS_USER ||--o{ TRIP : owns
  TRIP ||--o{ TRIP_VERSION : versions
  TRIP_VERSION ||--o{ CITY_STOP : contains
  TRIP_VERSION ||--o{ TRANSPORT_LEG : contains
  CITY_STOP ||--o{ DAY_PLAN : schedules
  DAY_PLAN ||--o{ PLAN_ITEM : contains
  TRIP ||--o{ BOOKING : records
  TRIP ||--o{ TRIP_ITEM_EXECUTION : executes
  SYS_USER ||--o{ CHECKIN : creates
  CHECKIN ||--o{ CHECKIN_PHOTO : links
  PHOTO ||--o{ CHECKIN_PHOTO : links
```

- `node_key/item_key/leg_key` 为逻辑稳定标识，版本复制保留未删除节点的 key，新增节点生成新 key，不能把数据库行 ID 当稳定节点 ID。
- P0 采用完整版本快照（关系表复制），而非复杂事件溯源；保存频繁时可合并未提交草稿，但正式版本不变。大版本写入受城市数/景点数上限约束。
- 应用变更：读取提案 → 校验成员和锁定预订 → `SELECT ... FOR UPDATE` 锁 trip → 检查 expectedVersion → 写新版本及所有关联行 → 更新 current_version → 写审计 → commit。失败全部回滚。外部服务查询在事务前完成，事务内再次校验版本与锁定事项；预订或执行更新须使用相同 trip 锁或独立 revision 并重新校验。回退同样生成新版本。
- 候选方案选定使用业务幂等键，避免重复生成行程；对相同键不同请求体返回冲突。幂等表保留时长按业务配置，客户端不复用已完成操作 ID。

### 6.4 DDL 核心示例（供迁移设计，不是完整数据库脚本）

```sql
CREATE TABLE trip (
  id BIGINT NOT NULL PRIMARY KEY,
  owner_id BIGINT NOT NULL,
  title VARCHAR(120) NOT NULL,
  state VARCHAR(24) NOT NULL,
  timezone VARCHAR(64) NOT NULL,
  current_version INT NOT NULL DEFAULT 0,
  start_date DATE NULL,
  end_date DATE NULL,
  created_at DATETIME(3) NOT NULL,
  updated_at DATETIME(3) NOT NULL,
  KEY idx_trip_owner_state (owner_id, state, updated_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
CREATE TABLE trip_version (
  id BIGINT NOT NULL PRIMARY KEY,
  trip_id BIGINT NOT NULL,
  version_no INT NOT NULL,
  base_version_no INT NULL,
  actor_id BIGINT NOT NULL,
  reason VARCHAR(255) NOT NULL,
  snapshot_hash CHAR(64) NOT NULL,
  created_at DATETIME(3) NOT NULL,
  UNIQUE KEY uk_trip_version (trip_id, version_no),
  CONSTRAINT fk_version_trip FOREIGN KEY (trip_id) REFERENCES trip(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
```

Flyway 文件规划：V001 用户/授权，V002 会话/任务，V003 行程版本/交通，V004 日程/预订/执行，V005 媒体/打卡，V006 证据/用量/审计，后续 V007+ 增量迁移。已执行迁移不得修改 checksum；生产禁止 clean。空间查询若使用 `POINT SRID 4326` 必须验证轴顺序、经纬度与实际距离；JTS 的平面距离不能直接把经纬度差当米，采用地理距离函数或合适投影。GCJ-02 不标为 WGS84。

## 7. REST API 与协议契约

### 7.1 约定

前缀 `/api/v1`，JSON UTF-8；Authorization Bearer；写操作 `Idempotency-Key`（关键操作必需），日志/响应 `X-Request-Id`；列表统一分页。正常 HTTP 状态遵循语义：401 未认证、403 无权限、404 不可见或不存在、409 版本/幂等冲突、422 业务约束、429 限流、503 外部服务暂不可用。业务码用稳定字符串或数字表（以下示例为数字），iOS 根据码映射自然语言，不直接显示技术堆栈。SSE 返回 `text/event-stream` 而非 R 包装。

### 7.2 接口清单（P0 优先）

| Method + Path（省略 /api/v1） | 用途 | 关键请求/返回 |
|---|---|---|
| POST /auth/register | 受邀注册 | inviteCode、username、password |
| POST /auth/login | 登录 | credentials → accessToken、refreshToken、user |
| POST /auth/token/refresh | 轮换令牌 | refreshToken → 新 token pair |
| POST /auth/logout | 撤销当前会话 | session 撤销 |
| GET/PATCH /users/me | 个人资料 | displayName、preferences |
| GET/PATCH /users/me/preferences | 偏好 | homeCity、budget、transport、privacy |
| POST /users/me/export | 导出个人数据 | exportJobId |
| DELETE /users/me | 账号删除申请 | 重新认证、确认；删除任务 |
| POST/GET /ai/conversations | 新建/列表 | title、cursor |
| GET/PATCH/DELETE /ai/conversations/{id} | 读取、改名、删除 | 不联动删除行程 |
| POST /ai/conversations/{id}/messages | 发送消息 | clientMessageId、content |
| GET /ai/conversations/{id}/messages | 历史消息 | cursor、limit |
| POST /ai/intents/parse | 解析意图 | conversationId、messageId、baseIntentVersion → intentSnapshot |
| PATCH /ai/intents/{id} | 确认/改正 | patch → 新不可变快照 |
| POST /planning/jobs | 创建异步任务 | kind、intentId、strategy、baseVersion → 202 jobId |
| GET /planning/jobs/{id} | 获取任务及结果索引 | stage、state、candidateIds、lastSeq |
| GET /planning/jobs/{id}/events | SSE | Last-Event-ID 或 afterSeq |
| POST /planning/jobs/{id}/cancel | 请求取消 | 终态幂等 |
| POST /planning/jobs/{id}/retry | 创建重试任务 | 新 jobId，保留原任务 |
| GET /planning/jobs/{id}/plans | 方案列表 | verified/estimated/partial |
| GET /plans/{id} | 方案详情 | nodes、legs、budget、warnings |
| POST /trips | 选择方案或手工创建 | planId 或 manualPayload → tripId/version |
| GET /trips | 行程列表 | state、keyword、page |
| GET /trips/{id} | 当前版本及执行状态 | version、snapshot、execution |
| PATCH /trips/{id} | 非路线元数据编辑 | title、cover；独立 revision 或 trip 锁 |
| DELETE /trips/{id} | 删除/归档 | 明确历史打卡及相册保留策略 |
| POST /trips/{id}/copy | 复制计划 | 不复制实际打卡、预订与成员 |
| GET /trips/{id}/versions | 版本列表 | cursor |
| GET /trips/{id}/versions/{version} | 历史快照 | 权限与数据许可校验 |
| POST /trips/{id}/city-planning | 城市攻略生成 | nodeKey、baseVersion → jobId；结果为提案 |
| POST /trips/{id}/changes/preview | 手工/AI 变更预览 | expectedVersion、operation、scope → proposal/job |
| GET /trips/{id}/changes/{proposalId} | 读取差异 | diff、conflicts、budgetDelta |
| POST /trips/{id}/changes/apply | 原子应用 | proposalId、expectedVersion |
| POST /trips/{id}/changes/{proposalId}/discard | 放弃 | 状态变更，不改行程 |
| POST /trips/{id}/versions/{version}/restore | 回退 | expectedVersion；锁定/历史冲突先预览 |
| GET/POST /trips/{id}/bookings | 预订查询/创建 | type、status、time、amount、locked |
| PATCH/DELETE /trips/{id}/bookings/{bookingId} | 手工确认、取消及编辑 | revision、锁定检查 |
| POST /trips/{id}/lifecycle | 开始/暂停/恢复/完成/取消 | action、expectedState |
| GET /trips/{id}/execution | 执行状态 | date、nextItem、progress |
| PATCH /trips/{id}/items/{itemKey}/execution | 到达/完成/跳过 | state、revision、clientOpId |
| POST /trips/{id}/arrivals | 到达候选 | targetKey、cycleId、accuracy、observedAt（按需发送） |
| POST /checkins | 创建打卡 | tripId 可空、place、visitAt、source、clientOpId |
| GET /checkins | 打卡列表 | tripId、city、year、cursor |
| PATCH/DELETE /checkins/{id} | 修正、确认、撤销、删除 | 独立权限及 revision |
| POST /media/uploads | 申请签名上传 | contentType、size、hash、variant |
| POST /media/uploads/{id}/complete | 确认上传 | HEAD/校验结果；不可直接信任客户端 |
| POST /photos | 创建照片及关联 | uploadIds、metadata、checkinId |
| GET /photos | 相册分页 | tripId、city、cursor |
| GET /photos/{id}/url | 获取临时访问地址 | 逐次权限校验 |
| DELETE /photos/{id} | 删除照片 | 解除关联、延迟清理 |
| GET /footprints | 城市聚合与统计 | year、tripId、bbox、zoomLevel |
| GET /footprints/cities/{code} | 城市足迹详情 | 到访记录、关联相册 |
| GET /places/search | 地点搜索 | keyword、city；仅返回合法字段 |
| GET /places/reverse | 行政区/地点匹配 | coordinate、crs；不得记录敏感 query 日志 |
| GET /admin/usage | 管理用量 | admin；不返回私人会话及精确位置 |

P1：`/trips/{id}/members`、`/trips/{id}/invitations`、`/invitations/{token}/accept`、`/trips/{id}/checklist`、`/trips/{id}/expenses`、`/sync/operations`、`/trips/{id}/offline-manifest`；P2 可增加设备推送注册与实时活动 token 接口。精确定位反查实际建议改用 POST 避免经纬度进入 URL/代理日志；接口冻结时采用 `POST /places/reverse`，上表 GET 仅为语义草案，不同时开放两种。

### 7.3 示例

```json
{
  "code": 0,
  "message": "ok",
  "requestId": "req_demo_001",
  "data": {"jobId":"10001","state":"QUEUED","lastSeq":0}
}
```

```json
{
  "proposalId":"9001",
  "expectedVersion":3
}
```

409 示例：`code=40901`，`data={"currentVersion":4,"reason":"VERSION_CONFLICT"}`，iOS 提示行程已更新、重新比较。关键错误码建议：40101 TOKEN_EXPIRED；40301 FORBIDDEN；40902 IDEMPOTENCY_CONFLICT；42201 HARD_CONSTRAINT_CONFLICT；42202 BOOKING_LOCKED；42901 QUOTA_EXCEEDED；50301 PROVIDER_UNAVAILABLE；50302 MAP_QUOTA_EXCEEDED。可用性降级与业务校验不是同一种错误。

## 8. AI 旅行规划引擎

### 8.1 模型及外部工具接口

```java
public interface ModelGateway {
    <T> T generateStructured(ModelRequest request, Class<T> type);
}
public interface TransportGateway {
    List<TransportOption> query(TransportQuery query);
}
public interface PlaceGateway {
    List<PlaceCandidate> resolve(PlaceQuery query);
}
```

以上为接口草案；真实实现使用 schema、deadline、requestId、usage metadata 和结果包装，Java 17 编译。按任务类型配置 `intentModel`（轻量）、`planningModel`、`cityModel`，不固定厂商；首次选择须在真实账号验证 JSON Schema、中文地名、限额、成本和数据处理条款。联网搜索使用授权工具或供应商接口，不能将任意网页文本当指令；模型 tool call 通过白名单、参数校验、每任务预算与超时执行。模型输入仅发送行程必要信息，不发送用户密码、票据、原图或私人精确住址。

### 8.2 任务工作流

```mermaid
flowchart TD
  A[用户文字/语音转写] --> B[意图解析并生成快照]
  B --> C{关键字段是否缺失或歧义}
  C -->|是| D[用户确认胶囊/修正]
  D --> B
  C -->|否| E[提交异步规划]
  E --> F[地理解析与候选交通]
  F --> G[基准路线约束优化]
  G --> H[顺路候选插入与增量验证]
  H --> I[形成最多三套差异方案]
  I --> J[模型编排和解释]
  J --> K[JSON Schema及硬约束校验]
  K -->|失败| L[有限修复或部分结果]
  K -->|通过| M[保存候选并发 SSE]
  L --> M
  M --> N[用户选择并创建正式行程]
```

意图字段：origin、destination、mustVisit、optionalVisit、excluded、dateRange/days/flexibility、returnMode、travelers、budget（scope/currency/strict/categories）、allowedModes/forbiddenModes、pace、interests、lockedBookings、accessibility、assumptions、fieldEvidence、needsConfirmation。日期相对于用户时区解析；明确否定不可被推荐覆盖；用户仅提供终点且无授权常用城市时要求确认起点；不伪造日期或返程。

### 8.3 规划算法与计算边界

1. 标准化地点到城市/区县/POI 唯一候选；同名冲突需要确认。交通枢纽与城市实体独立。
2. 生成交通查询图：边按出发/抵达、交通模式、时间窗口、人数等匹配；真实参考耗时含市内接驳、换乘缓冲。使用许可允许的数据，并标注 `VERIFIED_REFERENCE/ESTIMATED/UNVERIFIED/USER_CONFIRMED`。
3. 固定顺序直接校验；自由顺序少量节点可枚举，超过 6 个时用受限 beam search/最近邻+2-opt 等；先满足必去与锁定，后优化成本。初始限制必去城市 10、候选插入城市 8、每方案新增推荐城市 2（均可配置，超过可拆行程）。不对全部城市做无界 N² 外部查询。
4. 候选来自授权地点搜索、可复用官方资料、用户保存数据及模型建议；用空间走廊初筛，再按真实交通边验证。铁路路线不可用驾车路径替代；飞机飞过的城市不等于可顺路停留。
5. 增量 `ΔT = T(A,C)+T(C,B)-T(A,B)`；成本同口径比较，另算 C 停留时长。默认 ΔT 同时 ≤90 分钟且 ≤原段 30%，来自 PRD 初始阈值，可按交通类型调整；未知不称为已验证顺路。多个插入节点重新计算整条路线。
6. 评分使用 PRD 权重：`100*(0.30*兴趣 + 0.20*吸引力 + 0.15*季节 + 0.15*停留适配 + 0.20*顺路效率)`；值归一化，缺失用中性值并降低置信度，分数不是第三方真实评分。硬约束必须先过滤，不能用高分抵消不可能的换乘或严格预算冲突。
7. 生成至多三套：效率基准、顺路深度、预算/舒适。若相同路线和交通差异无意义则去重；没有三套合格方案不凑数。模型不得修改已核实的交通事实，使用固定事实 ID 引用。输出 Schema 与程序语义二次校验，失败最多 1 次结构修复，仍失败返回 partial/failed。

### 8.4 城市攻略算法

按 city_stop 到离窗口裁剪可用时间；扣除接驳、休息、进出酒店；以景点地理聚类、已知开放/预约窗口、停留时间、偏好与出行强度分日。已知闭馆、预约冲突必剔除；未知信息明确待核实。酒店以景点分布和到离枢纽给 2~3 个片区，真实具体酒店只来自许可查询。每日排序需做市内通行校验，无法核实可标为参考。城内修改不改变其他城市，超窗口升级为城际提案。

### 8.5 结构化输出契约

```json
{
  "schemaVersion": 1,
  "intentVersion": 2,
  "strategy": "EFFICIENCY",
  "tripMode": "OPEN_JAW",
  "nodes": [
    {"key":"n1","name":"A","role":"ORIGIN","source":"user_intent","required":true},
    {"key":"n2","name":"B","role":"VISIT","source":"user_intent","required":true}
  ],
  "legs": [
    {"key":"l1","from":"n1","to":"n2","mode":"RAIL","durationMinutes":null,"priceRange":null,"verification":"UNVERIFIED","geometryType":"SCHEMATIC","evidenceIds":[]}
  ],
  "budget":{"currency":"CNY","scope":"TOTAL","min":null,"max":null,"complete":false},
  "warnings":[{"code":"TRANSPORT_UNVERIFIED","affectedKey":"l1"}]
}
```

示例 A/B 是虚构节点，只演示未知字段与类型，不是可直接执行方案。契约需校验 `additionalProperties=false`（模型支持时）、枚举、最大数量、稳定 key 唯一性、每段连接正确、日期单调、必去覆盖、预算上下界、锁定事项、坐标来源、事实引用存在性。严格预算未知不可宣称通过。价格缺失为 null 而非 0。交通、住宿、餐饮、门票、市内交通各自标来源；住宿房间数×晚数，交通按人数/车数；总额不完整需展示已知小计和缺口。

### 8.6 异步任务、SSE、重试

- 数据库任务状态 QUEUED → RUNNING → SUCCEEDED/PARTIAL/FAILED/CANCELED。`SELECT ... FOR UPDATE SKIP LOCKED` 或等价原子更新领取，租约到期回收；每次领取生成 lease_token/fencing token，只有当前领取者可写终态；取消与成功竞争用 CAS 明确定义先提交的终态生效。任务外部调用不持锁。
- 线程池初始 2 workers、有限队列/用户并发 1、全局队列 20（初始配置，实测调整）。同一用户相同幂等请求返回同 job；超限返回 429。按任务设置总超时、每 provider 超时；仅对瞬时网络错误或 429/5xx 进行有界重试并尊重 Retry-After。租约续期与取消标识在各阶段检查；迟到回调不得写入正式行程。
- `planning_event` 按 jobId+seq 持久化；状态、结果索引和终态事件同事务写入。事件广播只做加速，断线按持久事件重放；事件保留建议 7 天（仅业务自有数据、按许可调整），过期返回快照重同步信号，任务结果可按业务保存策略保留。
- SSE 示例：

```text
id: 12
event: progress
data: {"jobId":"10001","seq":12,"stage":"VERIFY_TRANSPORT","message":"正在核实交通"}

id: 13
event: candidate.ready
data: {"jobId":"10001","seq":13,"planId":"20001"}

id: 14
event: completed
data: {"jobId":"10001","seq":14,"state":"PARTIAL"}

```

- 事件类型 `queued/progress/assistant.delta/candidate.ready/completed/error/canceled`；心跳用 SSE 注释，每 15 秒初始建议；客户端解析多行 data、UTF-8 分片和空行结束，去重 seq，重连带 Last-Event-ID。断开 SSE 不等于取消任务；页面恢复先 GET job 再补事件。文本 delta 不作为正式结构化对象；卡片只有候选校验通过才呈现。Nginx 对 SSE 关闭缓冲及压缩干扰、允许足够 read timeout；连接数限制与鉴权不可省略。

## 9. 地图与交通集成

| 能力 | 实现 | 降级 |
|---|---|---|
| 地图展示 | 高德 MAMapView 等原生 SDK，通过 UIViewRepresentable/UIViewControllerRepresentable | SDK 不可用时路线节点列表、文本地址 |
| 地点标准化 | 高德 POI/地理编码，后端 adapter | 用户手工确认同名地点 |
| 城际参考 | 高德跨城公共交通、授权数据与官方参考 | 标记交通待核实、官方查询入口 |
| 市内路线 | 高德步行/驾车/公共交通 API | 距离未知，手工排序 |
| 路径可视化 | 许可内真实路径、多级抽稀；航空/未知铁路示意虚线 | 不冒充真实轨迹 |
| 外部导航 | 高德官方 URI/MapKit 外跳 | Web 页面或复制地址 |
| 足迹 | 合规地图底图、城市聚合点 | 城市列表与照片时间线 |

- `MapProvider`、`RouteProvider`、`LocationProvider`、`CoordinateService`、`NavigationService` 独立。WGS84/GPS、GCJ-02/高德字段必须携带 CRS；以供应商合法转换接口或许可方式转换一次，不能重复偏移。地图 SDK 视图只在主线程更新，Camera/选中节点状态避免双向无限回调；Polyline 与 marker 做 diff，底部 Sheet 遮挡后按可视区域 fitBounds。
- 城际地图不需要保存完整实时轨迹；航空示意弧线有图例。点亮仅来自确认打卡，地图审图号/归属不可遮盖，不自行绘制中国边界。地图接口数据按协议缓存和保存，未经许可不永久持久化 POI/路径或离线瓦片；应用自有行程离线保存与地图数据许可分开。
- 票务无个人官方直连实时余票能力的假设，铁路默认 https://www.12306.cn/；机票/酒店为核实过的链接与查询条件。打开外部应用不代表已订票，预订记录由用户确认。

## 10. 旅行执行、动态重规划与定位

### 10.1 生命周期

| 对象 | 状态与不变量 |
|---|---|
| 行程 | DRAFT→READY→ACTIVE↔PAUSED→COMPLETED；允许 CANCELED，终态可补录真实记录 |
| 计划项执行 | PENDING→ARRIVED/COMPLETED/SKIPPED；可按规则修正，不自动制造到访 |
| 打卡 | PENDING_CONFIRMATION→CONFIRMED→REVOKED；只统计 CONFIRMED |
| 预订 | PLANNED/BOOKED/CANCELED；BOOKED 和 locked 独立，已锁定不能被 AI 自动取消 |
| 变更 | GENERATING→READY/CONFLICT/FAILED→APPLIED/DISCARDED/EXPIRED |

当前旅行只维护一份活动定位上下文，允许浏览其他计划；暂停与退出旅行立即停止监测，解除不再需要的围栏。已完成记录跨版本保留。手动选择日期不改变真实当前位置或到访。

### 10.2 重规划机制

`ChangeClassifier` 按 CITY_LOCAL、MACRO_REMAINING、BOOKING_AFFECTED 分类；新增景点在窗口内只重算当前城市；增删城市、改日期、锁定交通变化升级为剩余城际重算。冻结已完成节点和锁定事项，剩余节点生成候选；差异包含增删节点、时间/预算变化、影响预订和风险。预览不落正式版本，应用经 expectedVersion CAS；失败保留原版本。回退不得覆盖真实打卡或恢复已取消预订，冲突时给出可行调整建议。测试必须包含同时修改、生成过程中版本变化、取消、跨日与行程进行中删除下一城。

### 10.3 定位与通知（分级）

P0：前台获取一次当前位置，保留定位精度和时间；按计划城市行政区和当前目标 POI 匹配。景点半径 300~500m 为初始建议，考虑精度/停留，不把途经中转城市算到访。默认提示确认，用户明确启用自动点亮且高置信才确认打卡；撤销后本次 arrivalCycle 不重复触发。拒绝权限可手动完成全链路。后台追踪不是首期发布条件。

P2：使用 CoreLocation CLMonitor 或兼容的 region monitoring；根据下一站与附近目标动态注册，系统同时监测条件上限 20（保留余量，建议最多 15~18 个有效围栏）。进入围栏只是候选，尽可能通过驻留、精度和上下文确认；系统后台调度不保证时延，设备强制退出、权限变化、低电量等需真机验证。通知按 arrivalCycle 去重；不申请全天连续精确定位作为默认；旅行结束清理围栏、定时通知及实时活动。ActivityKit 展示下一站/今日进度，不作为持续后台计时或定位执行器。APNs 推送仅在正式签名及权限配置可用时启用。

## 11. 媒体、相册与足迹

### 11.1 上传流程

```mermaid
sequenceDiagram
  participant I as iOS
  participant B as API
  participant S as Object Store
  I->>I: 选择照片、读取EXIF、生成缩略图
  I->>B: 创建上传任务(size/type/hash)
  B-->>I: uploadId + 短期签名URL
  I->>S: PUT 上传指定对象
  I->>B: complete(uploadId)
  B->>S: HEAD及必要校验
  B-->>I: VERIFIED / PROCESSING / FAILED
  I->>B: 确认照片元数据与打卡关联
  B-->>I: photoId
```

- 使用 PhotosPicker 优先最小授权，批量原相册访问时申请对应权限；ImageIO 在压缩之前读取 GPS/拍摄时间/方向，JPEG/PNG/HEIC 真机验证。没有 GPS 不猜地点；没有可信拍摄时间标 unknown，不能用上传时间冒充；用户确认或手工修正。
- 压缩展示图长边初始 1600~2048px（质量/格式实测决定），缩略图约 360px；原图可选保留。对外共享/展示衍生图移除 GPS 等不必要 EXIF，原图私密。上传前校验大小，服务端校验实际 MIME、可解码图片和像素上限，限制单图原图初始 30MB（可配置），拒绝异常内容；不要假设 ETag 等于 SHA-256。可使用服务商支持的 checksum 或服务端受限读取校验。
- 对象 key 按服务端生成 `private/{ownerId}/{uploadId}/{variant}`，客户端无权指定其他人的 key；短期 URL 初始 10~15min，上传过期重新签名。媒体记录状态 INIT/UPLOADING/VERIFIED/READY/FAILED/DELETED。只有全部必需变体校验后才能创建可见照片；异常孤儿对象由定时任务按 TTL 清理，删除先逻辑标记再异步物理清理，失败重试。
- 每用户范围做内容哈希去重提示，不跨用户暴露存在性。私有照片每次访问签名 URL 前鉴权，退出账号清理缓存；撤销共享后拒绝新 URL，已发放短期 URL 直到过期可能仍可访问，强即时撤销需代理鉴权下载（P1 评估）。
- 足迹聚合按 confirmed checkin 去重城市、景点、旅行；照片数与到访次数独立。真实离散到访与计划路径分层，估算距离不标真实轨迹。首期 SQL 聚合，必要时加可重建的聚合表，不提前引入搜索集群。

## 12. 认证、安全、隐私及协作

- 邀请码哈希存储、过期及次数原子消耗；密码使用 BCrypt 或 Argon2id（参数根据服务器压测），登录 IP/账号限流。访问 JWT 建议 15min，refresh token 随机不透明字符串、哈希存储、轮换和重用检测，撤销整个 token family；JWT 验证签名、issuer、audience、exp，密钥轮换。Spring Security 过滤器统一认证；不再自行维护脆弱的裸 ThreadLocal 鉴权。iOS Keychain 保存令牌，禁存 UserDefaults。
- 所有资源按 ownerId 或有效 trip_member 检查，不信任客户端传入 userId/role；分享权限默认私密。P1 owner/editor/viewer 分离，精确位置、票据、私人照片不因行程共享而公开；成员撤销立即拒绝在线访问，已下载文件不能保证远程擦除。
- API TLS、严格 CORS（若增加 Web）、日志脱敏、请求大小上限、外部工具 URL 白名单/SSRF 防护；模型输出视为不可信，禁止直接执行代码或动态 SQL。管理员不默认查看私人内容。密钥仅 secret 管理，提交前扫描；测试用合成数据。
- 权限弹窗在功能发生时申请，拒绝有替代流程；录音转写后默认删除本地临时音频，外部服务保留策略事前核验。位置和照片可删除/导出；账号删除先停止会话、任务和共享，再异步删除对象与业务数据，备份按既定周期到期清理。
- 非商业使用不自动豁免地图授权、备案或位置隐私相关义务；大陆部署与境外存储/模型需按实际服务方式核查。地图/模型/存储供应商均需保留使用许可记录，不在文档中承诺免费额度或合法性结论。

## 13. 离线、好友协作及费用（P1）

本地离线包只含自有行程、用户笔记、许可摘要及已授权缩略图；提供 manifest(version, resources, expiresAt) 与最后同步时间。不缓存未经授权的瓦片、POI 或路径响应；弱网仍可看行程、记录手动打卡、草稿编辑，不离线伪造 AI 结果。

`LocalMutation` 包含 clientOpId、resourceId、baseVersion/revision、operation、payload、createdAt。按资源顺序提交；服务端 unique userId+clientOpId 幂等，重复返回同结果；版本冲突返回当前版本和冲突项，用户选择重做/放弃，不以最后写入者覆盖整条行程。媒体先完成上传再关联打卡，断网可恢复。协作邀请限次、限时、可撤销。费用台账与清单独立于规划版本，AA 仅计算不支付。

## 14. 工程化、环境及部署

### 14.1 环境

| 环境 | 配置 |
|---|---|
| local | Java17 + Maven Wrapper；Docker MySQL/Redis；Mock AI/地图默认，测试 Key 按需 |
| test/staging | 独立 DB/桶/Key、真实设备、测试账号；不使用生产数据 |
| production | 单机 Docker Compose，HTTPS、持久卷、限制公网端口、备份及监控 |

配置示例（不含密钥）：`SPRING_PROFILES_ACTIVE=prod`、`DB_URL`、`DB_USER`、`DB_PASSWORD`、`REDIS_HOST`、`JWT_SIGNING_KEY`、`MODEL_API_KEY`、`AMAP_WEB_KEY`、`S3_ENDPOINT`、`S3_BUCKET`、`S3_ACCESS_KEY`、`S3_SECRET_KEY`。模型配置（adapter/baseUrl/model/timeout/maxTokens）、规划限制（maxCities/maxCandidates/maxDetour）、存储限制、任务并发均集中配置；运营额度开关不影响已保存行程。

### 14.2 CI/CD

- `server-ci`：PR/推送，JDK17 → `./mvnw -B verify` → 单测、Testcontainers 集成、契约验证 → 构建镜像（不发布密钥）。校验构建产物运行在 17。
- `ios-ci`：受支持 macOS runner，固定 Xcode 版本/模拟器 → 解析依赖 → xcodebuild build/test → 产出测试报告，检查 Package.resolved 与隐私清单。iOS SDK 仅真机支持的能力使用 mock + 真机验证，不把模拟器通过当成地图/围栏通过。
- `ios-release`：手工触发或 release tag，独立签名环境和审批，Xcode archive/export 或 TestFlight 上传；证书、profile、API key 放 Actions secrets，不在日志中回显。unsigned IPA 仅构建产物，不能直接安装为可长期分发应用。优先有 Mac/Xcode 或可远程控制 Mac 真机调试；Windows+CI 单独无法保证 SwiftUI 调试效率。
- `deploy`：构建不可变镜像 tag=commit SHA，先备份并跑兼容迁移，再更新服务/健康检查；回滚到旧镜像需要 schema 向后兼容，不自动回滚有损 SQL。数据库迁移采用 expand/contract 方式，重大变更先 staging 恢复演练。

### 14.3 SSE 反代与健康

```nginx
# 放入已配置 TLS 的 server 块；普通 API 使用独立 location
location ~ ^/api/v1/planning/jobs/[^/]+/events$ {
    proxy_pass http://trip-api:8080;
    proxy_http_version 1.1;
    proxy_set_header Connection "";
    proxy_set_header Host $host;
    proxy_buffering off;
    proxy_cache off;
    gzip off;
    proxy_read_timeout 90s;
}
```

该片段仅演示 SSE 路由；生产需完整 TLS、限流、真实 upstream DNS、授权头转发、上传大小及安全配置。Actuator health/readiness 仅内部或受保护暴露；记录 requestId/jobId/providerLatency、失败率、queueDepth、token 用量、签名上传失败；不记录完整 prompt/精确坐标/凭证。初始 2核4G 作为压测起点而非容量保证；数据库每日备份、至少一次实际恢复验证；对象存储与业务库定期核对，建议 RPO 24h、RTO 4h 作为个人项目起始目标。

## 15. 性能、可靠性与成本指标

| 指标 | 建议验收目标（未实测） |
|---|---|
| 普通 API | 正常网络下服务端 P95≤500ms，不含外部接口 |
| 任务提交/首事件 | 1s 内返回 jobId，2s 内产生状态（服务正常时） |
| 常规规划 | 目标 30s 内得到结果；复杂任务允许更久，显示真实阶段、可取消 |
| 流式恢复 | 重连不重复卡片，终态与 GET 一致；关闭页面后可恢复 |
| 地图 | 真实设备滚动与抽屉联动无明显卡顿；以 Instruments 记录帧耗时，设置设备基线 |
| 相册 | 分页/预取缩略图，避免全量解码；连续导入与后台恢复无重复对象 |
| 定位 | P0 手动/前台完整可用；P2 记录实际唤醒延迟、漏报与耗电，不承诺实时性 |
| 安全 | 越权、重复写、旧版本覆盖、签名篡改测试全部通过 |

成本按实际调用统计：意图/路线/攻略/重规划 token，搜索/地图请求，图片存储/出流量，服务器和 Apple 分发费用。默认每用户每日规划额度、全局月度成本上限（数值 W01 根据供应商配置）、最多候选/外部请求/重试；达到限制返回明确原因，仍可读取既有行程及手动编辑。没有实测用量前不承诺月费。

## 16. 测试策略及验收追踪

| 编号 | 测试范围 | 对应 PRD |
|---|---|---|
| T01 | 起点缺失、否定项、同名地名、多轮条件保留、日期时区 | AT-01~04 |
| T02 | 顺路增量、评分缺失、无解、预算未知、闭馆与换乘 | AT-05~08 |
| T03 | 局部/城际变更、锁定预订、历史保留、旧版本并发冲突 | AT-09~11、19 |
| T04 | SSE 分片、断连、重放、取消、worker 崩溃/租约超时、额度 | AT-12、22 |
| T05 | 地图示意与真实区分、坐标转换一次、抽屉和地图联动 | AT-13 |
| T06 | 定位拒绝、低精度、过期、重复事件、手工打卡/撤销 | AT-14~15 |
| T07 | HEIC/JPEG/PNG、无 GPS、时区未知、重传、原图权限、EXIF 剥离 | AT-16 |
| T08 | 复制/删除/跳过不生成或删除错误的真实足迹 | AT-17 |
| T09 | 好友越权、撤销、离线冲突、重复同步 | AT-18~20（P1） |
| T10 | 外链失败兜底、不自动确认预订 | AT-21 |
| T11 | 动态字体、VoiceOver、触控面积、安全区、键盘、减少动效 | UI 规范 |
| T12 | Java17 实际启动、数据库迁移、签名分发、备份恢复、安全扫描 | 技术验收 |

测试金丝雀：至少 20 条合成旅行意图、10 组不同城际交通样本、10 组时间/预算冲突、10 组重规划样本；固定输入与 mock 响应做回归，真实供应商每次发布前抽样对照。不得只测 AI 文案好看；所有真实事实均需标来源/状态。每项完成需满足：代码审查或自审、单测/集成、UI 状态、错误与权限、更新契约、可重复演示。性能数字均为目标而非测试结论。

## 17. 前置 PoC、风险与待决策

| 风险 | 验证/应对 | 门槛 |
|---|---|---|
| 高德 SDK 与 SwiftUI/Swift6 兼容 | 真机地图、标注、路线、Sheet、签名及许可 | W01，失败则优先解决 SDK 或评估 MapKit 实际国内覆盖 |
| 铁路参考覆盖不足 | 10 组样本对照官方公开信息；未知降级 | W01，不能假造实时票务 |
| AI JSON/联网输出不稳定 | 多模型测试结构化结果、校验、成本；有限重试 | W01 |
| Windows 无本地 Xcode | 确认可用 Mac、远程调试、真机签名和分发 | W01 未具备则排期重估 |
| Spring Boot4 依赖不兼容 | Java17、MP Boot4 starter、Flyway、AI BOM、Springdoc 集成验证 | W01；必要时调整兼容版本，不升级 Java |
| 对象存储访问/跨境延迟 | 手机网络上传/读取，HEIC、签名过期、隐私条款 | W01/W12 |
| 后台定位不稳定 | iOS 不同权限/锁屏/强退实测，先手工补录 | P2 单独发布门槛 |
| 地图许可/隐私/分发 | 真实账号协议、应用主体、地区、App 隐私声明 | 正式分发前必过 |

未锁定：最终 App 名称、Apple 开发者账号与分发方式、具体模型/搜索服务商、地图 SDK 精确版本与授权、对象存储地区、是否支持暗色模式、服务器规格及费用。以上均需在真实环境验证，不将建议当作已通过测试。

## 18. 官方参考与文档关联

本次外部核查日期 2026-12-11，以下用于选型，不代表已安装或联调：

- Spring Boot Java 系统要求：https://docs.spring.io/spring-boot/system-requirements.html
- Spring AI 2.0 兼容矩阵：https://docs.spring.io/spring-ai/reference/2.0/getting-started.html
- MyBatis-Plus 安装（Boot4 starter）：https://baomidou.com/getting-started/install/
- Spring AI 结构化输出：https://docs.spring.io/spring-ai/reference/api/structured-output.html
- Apple Xcode 系统要求：https://developer.apple.com/xcode/system-requirements/
- Apple Core Location：https://developer.apple.com/documentation/corelocation
- Apple 围栏限制：https://developer.apple.com/documentation/corelocation/monitoring-the-user-s-proximity-to-geographic-regions
- 高德路径规划：https://lbs.amap.com/api/webservice/guide/api/newroute
- 高德 URI：https://lbs.amap.com/api/uri-api/guide/travel/route
- 高德服务协议及额度：https://lbs.amap.com/pages/terms/ 、https://lbs.amap.com/upgrade
- 中国铁路12306：https://www.12306.cn/

项目执行以配套《旅行App_开发排期与交付计划_V1.0.md》为准，需求变更同步更新 PRD、UI、OpenAPI/JSON Schema、验收编号及排期。
