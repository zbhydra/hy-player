export const meta = {
  name: 'hyplayer-phase-r-revision',
  description: '修复 Phase R 红队发现的文档级 P0/P1，区分证据门禁，并重新复核',
  phases: [
    { title: 'Fix Docs', detail: '按文件分组修复跨文档矛盾' },
    { title: 'Verify', detail: '文档级 P0/P1 清零检查' },
    { title: 'Red Team', detail: '最终红队 PASS_WITH_GATES 判定' },
  ],
}

const ROOT = 'E:/work/project/hy-player'
const DOCS = ROOT + '/docs'
const R = DOCS + '/research'

const FIX_SCHEMA = {
  type: 'object',
  properties: {
    files: { type: 'array', items: { type: 'string' } },
    fixed: { type: 'array', items: { type: 'string' } },
    remaining: { type: 'array', items: { type: 'string' } },
    notes: { type: 'string' },
  },
  required: ['files', 'fixed', 'remaining', 'notes'],
}

const VERIFY_SCHEMA = {
  type: 'object',
  properties: {
    docP0: { type: 'number' },
    docP1: { type: 'number' },
    evidenceOpen: { type: 'number' },
    findings: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          severity: { type: 'string', enum: ['P0', 'P1', 'P2'] },
          kind: { type: 'string', enum: ['DOC', 'EVIDENCE'] },
          doc: { type: 'string' },
          issue: { type: 'string' },
          fix: { type: 'string' },
        },
        required: ['severity', 'kind', 'doc', 'issue', 'fix'],
      },
    },
    verdict: { type: 'string', enum: ['PASS', 'FAIL'] },
  },
  required: ['docP0', 'docP1', 'evidenceOpen', 'findings', 'verdict'],
}

const RED_SCHEMA = {
  type: 'object',
  properties: {
    documentP0: { type: 'number' },
    documentP1: { type: 'number' },
    evidenceGatesOpen: { type: 'number' },
    contradictions: { type: 'array', items: { type: 'string' } },
    verdict: { type: 'string', enum: ['PASS_WITH_GATES', 'FAIL'] },
  },
  required: ['documentP0', 'documentP1', 'evidenceGatesOpen', 'contradictions', 'verdict'],
}

const COMMON = `
项目: E:/work/project/hy-player。Phase R 研究文档已完成，红队复核 FAIL。
必须先读:
- docs/REVIEWS_REDTEAM_v1.md（11 P0 / 20 P1 的完整清单）
- docs/GATES.md（证据门禁 G-E1..G-E9、G-T1..G-T10；不允许用改文字关闭）
- docs/DECISIONS.md（ADR-001..010 是最终裁决；ADR-006/008 是关键范围）
- docs/research/README.md
修复原则:
1. 统一到 DECISIONS ADR 的裁决，不另立范围。
2. 文档级 P0/P1 必须修掉；证据门禁保持 OPEN，相关功能标禁用/未验收。
3. 不写“已修复/已验证/6.3+ 即修复/FFmpeg 网络统一走 libcurl”等未证实绝对化表述。
4. 只改指定文件；不要改其他 agent 负责的文件；不要写业务代码。
5. 修改后用 grep 检查残留（/p/、4h、6.3+ 修复、M1.5 含 SMB、RTSP M2、DECISIONS 待写、ROADMAP v0.1 等）。
`

phase('Fix Docs')
log('四组并行修复：范围/安全/UX/路线图')
const fixes = await parallel([
  () => agent(`你是修订者 A，负责范围与核心架构。只改以下文件：
- ${DOCS}/ARCHITECTURE.md
- ${R}/01-playback-engine.md
- ${R}/92-performance.md
- ${R}/README.md
- ${DOCS}/DECISIONS.md

任务:
1. 修复 REVIEWS_REDTEAM_v1 的 P0-N1（范围回归）：ARCH/01/92 全部统一为 M1.5 不含 SMB/WebDAV/DLNA/投屏；M2 只 Engine B + Engine C SMB；RTSP/RTMP/FTP/SFTP M3；Engine C RTSP 不进入 M2 发布；FFmpeg net 变体不构建。搜索并修掉所有矛盾行（ARCH 237/365/460/691/695 等）。
2. 修复 P0-N2（libsmb2 绝对化）：ARCH 703/729、11 等；本组负责 ARCH/01/92/README；统一“6.3 宣称修复、覆盖未验证、SMB 禁用直到 G-E2”。
3. 修复 P1-N1（ARCH 陈旧 DECISIONS/REVIEWS/ROADMAP v0.1/ADR 编号/R-01 未裁决）与 P1-N2（/p/→/s/、127.0.0.1 vs LAN listener）、P1-N4（在 DECISIONS 新增 ADR-011 统一媒体库 schema，供 07/10/ARCH 引用）、P1-N5（ARCH/92 性能阈值统一引 92 §3.3/§5/§6）、P1-N9（README/01 的 --disable-network 表述改为“FFmpeg base 禁网；SMB 走 libsmb2 自定义 AVIO；HTTP/WebDAV 走 libcurl；RTSP 不构建”）、P1-N10（若本组文件含 spring token 则引 90）。
4. 在 ARCH 头部/§0.1/§13/§16 同步 DECISIONS/REVIEWS 已产出、ROADMAP v0.2、ADR 统一编号、R-01 已由 ADR-006 裁决。
5. 检查 ARCH 中 4h、/p/、“待写”、“ROADMAP v0.1”残留并清理。
返回 FIX_SCHEMA。`, { label: 'fix:core', phase: 'Fix Docs', agentType: 'general-purpose', schema: FIX_SCHEMA }),

  () => agent(`你是修订者 B，负责网络与安全文档。只改以下文件：
- ${R}/08-network-sources.md
- ${R}/09-cast-background-pip.md
- ${R}/11-security-privacy.md
- ${R}/12-build-native.md
- ${R}/93-security-threat-model.md

任务:
1. 修复 P0-N2：11 中“libsmb2 必须 ≥6.3（修复 CVE）”改为“6.3 宣称修复 CVE-2025-57632，覆盖未验证；SMB 禁用直到 G-E2（SHA256/上游 diff/PoC/ASan fuzz）”；检查 08/09/12/93 同类绝对化。
2. 修复 P1-N2：代理路径统一为 /s/<token>/<assetId>/<sanitized-name>；清除 /p/；TTL 硬上限 2h、空闲 90s；LAN listener 绑具体 LAN IP，本地回环另开仅 127.0.0.1；并发/CPU 常量以 93 为唯一源并在 09/11 引用。
3. 修复 P1-N9：93 “已验证”并发改为“设计常量，待 CI/真机证据”；08 中“全局明文”与 11/93 的默认 false/domainSettings 统一到 ADR-004；不可按 LAN IP 放行时功能不可用，不退回全局明文。
4. 修复 P1-N7（07 的 TLSSocketServer @10 vs @12 不归本组，跳过；09 的 API20 单连续任务表述改为“设计约束，SDK 注释不完整，待真机/文档复核”）。
5. 将 G-T1/G-T2/G-T3/G-T10 相关段落改为“门禁 OPEN，见 GATES.md”，不得写“已完成/已验证”。
6. 清除 11/93 中“安全/合规通过”的绝对化，统一“条件通过（文档级）/未通过真机渗透/供应链/法务”。
返回 FIX_SCHEMA。`, { label: 'fix:security', phase: 'Fix Docs', agentType: 'general-purpose', schema: FIX_SCHEMA }),

  () => agent(`你是修订者 C，负责 UX/动效/API/媒体库域文档。只改以下文件：
- ${R}/05-subtitles.md
- ${R}/06-player-ui-gestures.md
- ${R}/07-media-library-files.md
- ${R}/10-app-shell-adaptive.md
- ${R}/90-motion-design-system.md
- ${R}/91-visual-effects.md

任务:
1. 修复 P1-N10：05/06/07 中所有自造 spring/duration（120ms spring、180ms springMotion(0.3,0.6)、200/250ms springMotion 等）删除或改为引用 90 §1.6 的 token；spring 不写 duration，统一 springMotion 参数；只保留 90 登记过的值。
2. 修复 P1-N4：07 与 10 的媒体库 schema 统一为 DECISIONS ADR-011（请先读 DECISIONS；若 A 尚未写入 ADR-011，则统一为：media_item(uri UNIQUE, fingerprint, source_type, ...)、playback_progress(media_id PK, position_ms, updated_at)、subtitle_pref(fingerprint PK, ...)、history 使用 media_id；07/10 引用 ADR-011，不再各写一套）。
3. 修复 P1-N5：06 本地首帧 ≤1s 改为引用 92 PB-OPEN-01；10 播放态 UI GPU <3ms 改为 ≤1ms 并引 91/ARCH；删除与 92 冲突的数值。
4. 修复 P1-N7：07 L-18 统一 TLSSocketServer @10；10 G-21 HdsTabsMiniBar 写“接口/多数字段 @23，barLayoutMode @24/设备 26”；91 同步；04 不在本组。
5. 检查 90/91 的 motion/effect token 与门控是否与 92/94 一致；P0 播放态抑制必须无条件 OFF（不按 page 收窄）。
6. 清除“已验证/已完成”绝对化；D/C 项标未验收。
返回 FIX_SCHEMA。`, { label: 'fix:ux', phase: 'Fix Docs', agentType: 'general-purpose', schema: FIX_SCHEMA }),

  () => agent(`你是修订者 D，负责路线图/总表/测试与审核记录。只改以下文件：
- ${DOCS}/ROADMAP.md
- ${R}/00-feature-inventory.md
- ${R}/94-test-matrix.md
- ${R}/13-testing-accessibility-i18n.md
- ${DOCS}/REVIEWS.md

任务:
1. 修复 P1-N3：ROADMAP K-04 与 00 K-04 备注改为“mini/full 同一根 XComponent/同一 lease；cast 不本地渲染；PiP 用当前页 lease pin；仅 preview 独立 lease”；与 ADR-002/ARCH/10 G-24 一致。
2. 修复 P1-N5：ROADMAP §1.3 8h soak 100 切轨改为 ≥99%（引 PB-SOAK-03/92 §13）；ARCH 由 A 修；ROADMAP 性能表统一引 92。
3. 修复 P1-N6：重算 E/D/C 统计（逐行实际 E132/D53/C30；N-03 为 C）；修正 N-13 重复计数（M2=70、M3=21，总数 215）；§3.9 标题与实际 ID 数一致；M2 子里程碑不含 RTSP/RTMP/FTP/SFTP，若含 N-13 需注明“门禁 M3”。
4. 修复 P1-N8：REVIEWS §0 的 8/8 改为“P0-E 9 项 + P0-N 文档 2 项”；§4.1 与 GATES 对应；§5 不再写每份 P1=0，而是“文档级 P1 已修/证据 P1 OPEN”；六类 review 与五类记录的口径统一（说明产品+红队合并，或补一类）。
5. 修复 P2：94 用例计数统一；ROADMAP/ARCH 陈旧引用；REVIEWS P0-01 交叉引用。
6. 将 ROADMAP 状态改为“Phase R 文档评审 v1.1：文档级 P0/P1 修复中；证据门禁 OPEN”；不要写 PASS。
返回 FIX_SCHEMA。`, { label: 'fix:roadmap', phase: 'Fix Docs', agentType: 'general-purpose', schema: FIX_SCHEMA }),
])

phase('Verify')
log('文档级 P0/P1 清零检查')
let current = fixes
let verify = await agent(`你是文档一致性验证者。只读，不写文件。

必读:
- docs/REVIEWS_REDTEAM_v1.md
- docs/GATES.md
- docs/REVIEWS.md
- docs/ROADMAP.md
- docs/ARCHITECTURE.md
- docs/DECISIONS.md
- docs/research/01..13、90..94、README、00

逐条核对 P0-N1/P0-N2 与 P1-N1..N10、P2（能修的）:
- grep 残留: "M1.5 含 SMB"、"M2.*RTSP"、"RTSP.*M2"、"6.3+.*修复"、"CVE-2025-57632.*修复"、"/p/"、"4h"、"DECISIONS.*待写"、"ROADMAP v0.1"、"DECISIONS/REVIEWS 待"、"springMotion(0.3,0.6)"、"120ms spring"、"≤1s"（本地首帧冲突）、"<3ms"（播放态 UI GPU）、"E133/D54/C28"、"M2 71"、"已验证"。
- 核对 M1.5/M2/RTSP/SMB 口径、libsmb2 表述、代理路径/TTL、Surface lease、媒体 schema、性能阈值、统计、API 版本、review 记录。
- G-E/G-T 允许 OPEN，但必须只出现在 GATES/REVIEWS/ROADMAP 风险区，且相关功能禁用/未验收；不得写“已关闭/已修复/已验证”。
输出 VERIFY_SCHEMA：docP0/docP1/evidenceOpen/findings/verdict。`, { label: 'verify:round1', phase: 'Verify', agentType: 'general-purpose', schema: VERIFY_SCHEMA })

let round = 0
while (verify && verify.verdict === 'FAIL' && round < 2) {
  round++
  const docFindings = (verify.findings || []).filter(f => f.kind === 'DOC' && (f.severity === 'P0' || f.severity === 'P1'))
  if (!docFindings.length) break
  log(`第 ${round} 轮修复 ${docFindings.length} 个文档问题`)
  await agent(`你是最终修订者。只读/可改文档，不写业务代码。

以下 DOC 类 P0/P1 仍未修:
${JSON.stringify(docFindings, null, 2)}

请逐条修复对应文档；用 grep 验证残留；不要动 GATES 的 OPEN 证据门禁，也不要写“已验证/已关闭”。返回 FIX_SCHEMA。`, { label: `fix:followup${round}`, phase: 'Verify', agentType: 'general-purpose', schema: FIX_SCHEMA })
  verify = await agent(`你是文档一致性验证者（第 ${round + 1} 轮）。只读。

重新核对 docs/REVIEWS_REDTEAM_v1.md 的 DOC 类 P0/P1、GATES.md 的 EVIDENCE 门禁，以及 docs/ROADMAP.md、ARCHITECTURE.md、DECISIONS.md、REVIEWS.md、research/*.md。
输出 VERIFY_SCHEMA。`, { label: `verify:round${round + 1}`, phase: 'Verify', agentType: 'general-purpose', schema: VERIFY_SCHEMA })
}

phase('Red Team')
log('最终红队：PASS_WITH_GATES 判定')
const red = await agent(`你是最终红队复核者。只读，不写文件。

审查:
- docs/ROADMAP.md
- docs/ARCHITECTURE.md
- docs/DECISIONS.md
- docs/REVIEWS.md
- docs/GATES.md
- docs/REVIEWS_REDTEAM_v1.md
- docs/research/*.md

判定口径:
- documentP0/documentP1 = 文档级矛盾/错误等级/未证实绝对化（必须为 0）。
- evidenceGatesOpen = GATES.md 中 OPEN 的证据门禁数量；允许 >0，但必须在 GATES 登记、相关功能禁用/未验收，且文档不写“已关闭/已修复/已验证”。
- 若文档仍有 P0/P1 矛盾，或把 OPEN 门禁写成已关闭，verdict=FAIL。
- 若文档级 0/0 且证据门禁登记完整，verdict=PASS_WITH_GATES。
输出 RED_SCHEMA。`, { label: 'redteam:final', phase: 'Red Team', agentType: 'general-purpose', schema: RED_SCHEMA })

return { fixes: current, verify, redTeam: red }
