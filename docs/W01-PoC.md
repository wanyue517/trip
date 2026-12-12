# W01 技术验证 · 0.0.1-poc

本阶段实现独立的 PoC 验证程序。路线验证页的节点和进度流使用合成数据。

## 复现

1. 在专用 MySQL 测试实例新建空数据库与测试用户，将 JDBC URL、用户名和密码分别设置为 `DB_URL`、`DB_USER`、`DB_PASSWORD`。本地用 Spring profile `poc`，服务默认监听本机 8080。
2. 进入 `server`，在 Windows 执行 `.\mvnw.cmd -B verify`，在 macOS/Linux 执行 `./mvnw -B verify`。用 Java 17 启动 `trip-bootstrap/target/trip-bootstrap-0.0.1-poc.jar`。
3. 在项目根目录执行 `python contracts/tests/smoke.py`，检查就绪、MySQL 读写、匿名访问拒绝，以及带游标的 UTF-8 事件重放。
4. GitHub Actions 的 `ios-ci` 使用 macOS 15 和 Xcode 26.3。打开共享 scheme `TripApp` 可在 Xcode 复现 iPhone 模拟器 UI 测试。
5. 使用授权模型前，设置 `TRIP_RUN_LIVE_MODEL_POC=true`，以及 `TRIP_MODEL_ENDPOINT`、`TRIP_MODEL_NAME`、`TRIP_MODEL_KEY`。Endpoint 为支持 JSON Schema 的 HTTPS Chat Completions 完整地址。Maven 验证会额外发送一条固定的虚构意图请求。CI 默认跳过这条请求。
6. 配置授权的 `AMAP_WEB_KEY` 后，运行 `python contracts/tests/live_amap.py` 采样交通覆盖。输出保留核实状态、查询时间、来源，以及可核实的距离、耗时和车次参考。
7. 在配置有 boto3 和测试凭证的环境中，设置 `TRIP_S3_ENDPOINT`、`TRIP_S3_TEST_BUCKET`、`AWS_DEFAULT_REGION`，运行 `python contracts/tests/live_s3.py`。使用专用测试桶，凭证需能写入、读取及清理 `trip-poc/` 下的测试对象。

## 依赖版本

| 依赖 | 本阶段版本 |
|---|---|
| Java / Maven Wrapper | 17.0.14 / Maven 3.9.9，Wrapper 3.3.2 |
| Spring Boot / MyBatis-Plus / springdoc | 4.1.3 / 3.5.18 / 3.2.1 |
| Flyway、MySQL Connector/J 和 Spring Security | 由 Spring Boot 4.1.3 BOM 锁定 |
| iOS | 部署目标 17，Swift 6 模式，云端 Xcode 26.3 |
| 可选高德地图 SDK | AMap3DMap-NO-IDFA 11.3.300，AMapFoundation-NO-IDFA 1.9.5 |

## M0 验证项

| 项目 | 验证方法 |
|---|---|
| 服务端 | Java 17 构建、本地 MySQL 8.0.37 迁移及 HTTP 冒烟通过。云端 MySQL 8.4 集成通过。 |
| iOS 模拟器 | 跟踪 `ios-ci` 中的编译与路线抽屉 UI 测试。 |
| 高德与铁路参考 | 使用独立高德 iOS 与 Web 测试 Key。对照 `contracts/fixtures/transport-samples.csv` 的十组候选，记录查询日期、数据来源、模式及核实状态。铁路参考不可用时标待核实，由用户查询官方渠道。存储字段以实际账号授权为准。 |
| 模型 | 先用本地 HTTP stub 覆盖结构化输出、失败、限额和超时，再用独立测试 Key 检查实际服务的 Schema 支持、耗时、用量和数据保留条款。 |
| 私有存储 | 用合成图片测试短期签名 PUT、HEAD、签名 GET、过期拒绝以及无签名访问拒绝。记录供应商配置和测试结果。 |
| iOS 真机及分发 | 确认 Bundle ID 与签名团队后，检查原生地图标注/折线和抽屉手势，验证麦克风授权、取消、中文转写及拒绝后继续输入，检查有无 GPS 的 JPEG/HEIC 和签名安装。 |

真机、授权数据、外部测试账号及许可记录仍需补齐。W02、W03 的工程基础和设计系统已先行验证。W04 账号后端与 M0 验收并行推进，两条线分别记录进度。

### 在 GitHub 跑供应商联调

在 [仓库环境设置](https://github.com/wanyue517/trip/settings/environments) 创建 `m0-providers`，只配置要联调的供应商。凭证放在对应环境的 Secrets。

| 探针 | Variables | Secrets |
|---|---|---|
| 高德交通 | 无 | `AMAP_WEB_KEY` |
| 模型 | `TRIP_MODEL_ENDPOINT`、`TRIP_MODEL_NAME` | `TRIP_MODEL_KEY` |
| 私有对象存储 | `TRIP_S3_ENDPOINT`、`TRIP_S3_TEST_BUCKET`、`AWS_DEFAULT_REGION` | `AWS_ACCESS_KEY_ID`、`AWS_SECRET_ACCESS_KEY`，使用临时凭证时增加 `AWS_SESSION_TOKEN` |

在 [M0 供应商工作流](https://github.com/wanyue517/trip/actions/workflows/m0-provider-checks.yml) 选择 **Run workflow → main**，再选择 `amap`、`model`、`storage` 或 `all`。手动运行才会调用供应商。日常推送只验证配置检查逻辑。

- 高德需要 Web 服务 Key。工作流产物 `amap-transport-coverage` 汇总十组路线的查询时间、来源与覆盖状态。铁路状态仍需按供给许可核对。
- 模型使用支持 JSON Schema 的 HTTPS Chat Completions 完整地址，发送一条固定虚构的中文意图。
- 存储使用专用私有测试桶。测试账号应能在 `trip-poc/` 下上传、读取和删除测试文件。工作流创建一张合成图片，验证签名失效后清理该对象。
- 工作流提示缺少字段时，只补对应探针的配置。若供应商限制来源 IP，使用允许当前来源的授权测试配置，或按本页的本地命令联调。

### 真机操作

- **录音与转写**。打开验证页，先输入一段文字，再允许录音和语音识别。说一段普通话并停止录音，确认转写追加到原有文字且可编辑。分别测试取消录音、取消转写、切到后台和拒绝权限，确认已有文字保留。录音和转写各有 30 秒上限，结束时清理临时录音。探针仅请求设备内转写，设备不支持时仍可输入文字。
- **照片元数据**。使用系统照片选择器分别选取有和没有 GPS 的 JPEG、HEIC。检查南纬或西经使用负值，缺少拍摄日期、时区或坐标显示为「未知」。探针只读取所选照片并展示元数据。
- **高德地图**。带 SDK 的 TestFlight 包内输入对应 Bundle ID 的 iOS Key 和已发布的应用隐私政策地址。先拒绝启用，确认节点列表可打开。再同意并加载地图，检查缩放、拖动、示例标注和示意线，打开节点抽屉后返回地图验证手势。地图验证不读取用户当前位置。云端无签名归档仅用于核对 SDK 和资源能否链接进构建。
- 发布新的测试包后，再把设备型号、iOS 版本、TestFlight 构建号和各项结果写入验收记录。模拟器只覆盖验证页面和手工输入入口。
