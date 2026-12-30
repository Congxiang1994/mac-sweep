#!/usr/bin/env bash
#
# cache-sweep.sh — 统一清理 macOS 应用缓存 / 日志 / 可重建残留
#
# ─────────────────────────────────────────────────────────────────────────────
# 一个入口：直接跑，扫完在终端里挑要清哪些。默认【只扫描 + 等你确认】，
# 没有你的明确输入，一个文件都不会动。
# 所有「删除」都是移入废纸篓（mv 到 ~/.Trash），不是 rm，随时可拖回。
#
# 整合了原来的 chrome-sweep / vscode-sweep / cherry-studio-sweep /
# wps-sweep / workbuddy-sweep / tencent_meeting-sweep 的标准（低风险）清理项，
# 以及跨应用的通用缓存残留：
#   · Chrome        浏览缓存 / GPU 缓存 / 组件升级缓存 / AI 模型缓存 /
#                   崩溃遥测 / 可重下组件 / 隐私痕迹 / profile 遥测 /
#                   旧日志 / Updater 缓存 / 已退出且无进程占用的临时克隆
#   · VS Code       渲染与 GPU 缓存 / 字节码与下载缓存 / Partitions 缓存 /
#                   Webview CacheStorage / 隐私追踪 / 历史会话日志 /
#                   崩溃转储 / 语言包译文缓存 / 系统级缓存 / LOG.old
#   · Cherry Studio Electron / 内置浏览器缓存 / 隐私追踪 / 历史日志 /
#                   Crashpad / LOG.old
#   · WPS            CEF 内核缓存 / 插件升级包 / 运行日志 / 崩溃备份 /
#                   在线素材缓存 / 网页统计痕迹 / PDF 缩略图等小缓存 /
#                   容器外缓存
#   · WorkBuddy     历史日期日志 / 轮转旧日志 / 已结束沙箱会话日志 /
#                   闲置 traces / 缓存目录 / Electron 渲染缓存 /
#                   过期记忆备份 / 过期日志与审计/崩溃/性能采样 /
#                   空会话目录（0 字节）/ 散落 .DS_Store
#   · 腾讯会议       按小时保留窗口的历史运行日志 / IM 历史归档 /
#                   已解压资源包 / WebKit 缓存 / 容器临时缓存 / 头像缓存
#   · 通用           DeepSeek Harness 更新缓存 / WXWork 容器 Cache /
#                   语雀下载残留 latest.dmg / 华为云会议日志 / 微信运行日志 /
#                   Homebrew · pnpm · npm npx · uv 缓存与包存储
#
# 【不会】列进清理清单（脚本内有硬防线，命中即拒绝）：
#   - 文档、聊天记录、数据库、账号、密码、Cookie、登录态、配置、历史、备份
#   - IndexedDB / Local Storage / WebStorange / Sessions / Extensions 等
#   - VS Code 的扩展本体、工作区状态、编辑历史、设置、Copilot 聊天记录
#   - WPS 的 WPS Cloud Files / OfficeSpace / 字体、账号、备份
#   - WorkBuddy 的 binaries / projects / plugins/cache / security / storage /
#     clipboard-images / blobs / file-history / appearance-resources
#   - 腾讯会议的数据库 / 偏好 / 账号 / 登录态 / 会议录制 / *.mmap2 / *.mmap3
#   - 微信 xwechat_files 下的聊天数据库、视频、图片、附件、文件
#   - 系统目录、/Library、/Applications、文档与桌面
#
# 与旧脚本的差异：
#   1) 不再提供 --aggressive（高代价项，如 PWA 离线数据、未保存文件备份、
#      动态资源本体/AI 模型、工作区状态、插件市场清单），一律不清理；
#   2) 应用运行中的项不再强制纳入：Chrome 临时克隆、DSH 更新缓存、
#      WXWork Cache、语雀 latest.dmg、微信/华为云会议日志在应用运行时会跳过，
#      并提示退出应用后重跑；其余缓存类仍可清理，报告区会给出运行中提示；
#   3) Chrome 临时克隆必须通过 lsof 确认无进程占用。

#
# 用法：
#   ./cache-sweep.sh                         # 扫描 → 列清单 → 交互选择
#   ./cache-sweep.sh chrome                  # 只列名字/路径含 chrome 的项
#   ./cache-sweep.sh chrome log              # 多个关键词 = 并集
#   ./cache-sweep.sh chrome --and cache      # 交集（同时含两词才算）
#   ./cache-sweep.sh --only chrome,wps       # 逗号连写，等价于空格分隔
#   ./cache-sweep.sh --scan                  # 只看报告，不进交互
#   ./cache-sweep.sh --clean chrome --yes    # 非交互清理（必须带判别力筛选词）
#   ⚠️ 裸 --clean 拒绝执行（退出码 2）；--clean --all --yes 被刻意堵死。
#
# 交互提示可以输入：
#   yes / all          全部移入废纸篓
#   1 3 5 / 1-4 / 1,3  只处理这些编号
#   pick               逐项确认（y=移入 n=跳过 q=结束）
#   q 或回车           结束，未处理的项原样不动
#
# 筛选（位置参数 / --only，可重复给）：
#   匹配「类别名 / 条目名 / 路径」的子串，忽略大小写；多个词默认并集，
#   --and 取交集。编号每轮重新排列，筛选一律按关键词走。
#
# 可调环境变量：
#   CHROME_SUP_DIR        默认 ~/Library/Application Support/Google/Chrome
#   CHROME_CACHE_DIR      默认 ~/Library/Caches/Google/Chrome
#   CHROME_CLONE_ROOT     默认 <DARWIN_USER_TEMP_DIR>/../X/com.google.Chrome.code_sign_clone
#   VSCODE_HOME           默认 ~/Library/Application Support/Code
#   VSCODE_LOG_COOLDOWN_MIN  VS Code 会话日志冷却分钟数，默认 60
#   CS_HOME               默认 ~/Library/Application Support/CherryStudio
#   WPS_CONTAINER         默认 ~/Library/Containers/com.kingsoft.wpsoffice.mac
#   WB_HOME               默认 ~/.workbuddy
#   WB_WORKSPACES         默认 ~/WorkBuddy
#   TRACE_MAX_AGE_MIN     WorkBuddy traces 闲置阈值，默认 60 分钟
#   SANDBOX_COOLDOWN_MIN  WorkBuddy 已结束沙箱冷却阈值，默认 5 分钟
#   EMPTY_SESSION_COOLDOWN_MIN  空会话目录最短年龄，默认 60 分钟
#   PERF_MAX_AGE_MIN      WorkBuddy 性能采样保留阈值，默认 1440 分钟
#   CRASHLOG_MAX_AGE_MIN  WorkBuddy 崩溃报告保留阈值，默认 10080 分钟
#   TM_CONTAINER          腾讯会议容器，默认 ~/Library/Containers/com.tencent.meeting
#   TM_LOG_KEEP_HOURS     腾讯会议运行日志保留小时数，默认 2
#
# 测试专用（生产环境不要设置）：
#   CACHE_SWEEP_TEST_MODE=1 + CACHE_SWEEP_RUNNING_APPS=chrome,dsh,...
#   （测试时强制设定「哪些应用正在运行」，其余路径用 HOME 隔离）
#
# ⚠️ 清空废纸篓后磁盘空间才真正释放。
# ⚠️ 本脚本不产生任何临时文件。
# ─────────────────────────────────────────────────────────────────────────────
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=sweep-common.sh
source "${SCRIPT_DIR}/sweep-common.sh"

# ═════════════════════════════════════════════════════════════════════════════
# 路径与环境
# ═════════════════════════════════════════════════════════════════════════════
CHROME_SUP="${CHROME_SUP_DIR:-${HOME}/Library/Application Support/Google/Chrome}"
CHROME_CACHE="${CHROME_CACHE_DIR:-${HOME}/Library/Caches/Google/Chrome}"
CHROME_CLONE_ROOT="${CHROME_CLONE_ROOT:-}"
if [ -z "${CHROME_CLONE_ROOT}" ]; then
  _user_tmp=$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null || true)
  _user_tmp="${_user_tmp%/}"
  _user_tmp="${_user_tmp%/T}"
  if [ -n "${_user_tmp}" ]; then
    CHROME_CLONE_ROOT="${_user_tmp}/X/com.google.Chrome.code_sign_clone"
  fi
fi

VSCODE_HOME="${VSCODE_HOME:-${HOME}/Library/Application Support/Code}"
VSCODE_LOG_COOLDOWN_MIN="${VSCODE_LOG_COOLDOWN_MIN:-60}"
CS_HOME="${CS_HOME:-${HOME}/Library/Application Support/CherryStudio}"
WPS_CONTAINER="${WPS_CONTAINER:-${HOME}/Library/Containers/com.kingsoft.wpsoffice.mac}"
WPS_DATA="${WPS_CONTAINER}/Data"

WB_HOME="${WB_HOME:-${HOME}/.workbuddy}"
WB_WORKSPACES="${WB_WORKSPACES:-${HOME}/WorkBuddy}"
TRACE_MAX_AGE_MIN="${TRACE_MAX_AGE_MIN:-60}"
SANDBOX_COOLDOWN_MIN="${SANDBOX_COOLDOWN_MIN:-5}"
EMPTY_SESSION_COOLDOWN_MIN="${EMPTY_SESSION_COOLDOWN_MIN:-60}"
PERF_MAX_AGE_MIN="${PERF_MAX_AGE_MIN:-1440}"
CRASHLOG_MAX_AGE_MIN="${CRASHLOG_MAX_AGE_MIN:-10080}"

TM_CONTAINER="${TM_CONTAINER:-${HOME}/Library/Containers/com.tencent.meeting}"
TM_HOME="${TM_CONTAINER}/Data/Library"
TM_GLOBAL="${TM_HOME}/Global"
TM_DATA="${TM_GLOBAL}/Data"
TM_LOGS="${TM_GLOBAL}/Logs"
TM_PKG="${TM_DATA}/DynamicResourcePackage"
TM_RES="${TM_DATA}/DynamicResource"
TM_AUDIO="${TM_DATA}/AudioModel"
TM_LOG_KEEP_HOURS="${TM_LOG_KEEP_HOURS:-2}"

# 环境变量可能是空的或被写成非数字 —— 回落到默认值
case "${VSCODE_LOG_COOLDOWN_MIN}" in ''|*[!0-9]*) VSCODE_LOG_COOLDOWN_MIN=60 ;; esac
case "${TRACE_MAX_AGE_MIN}" in ''|*[!0-9]*) TRACE_MAX_AGE_MIN=60 ;; esac
case "${SANDBOX_COOLDOWN_MIN}" in ''|*[!0-9]*) SANDBOX_COOLDOWN_MIN=5 ;; esac
case "${EMPTY_SESSION_COOLDOWN_MIN}" in ''|*[!0-9]*) EMPTY_SESSION_COOLDOWN_MIN=60 ;; esac
case "${PERF_MAX_AGE_MIN}" in ''|*[!0-9]*) PERF_MAX_AGE_MIN=1440 ;; esac
case "${CRASHLOG_MAX_AGE_MIN}" in ''|*[!0-9]*) CRASHLOG_MAX_AGE_MIN=10080 ;; esac
case "${TM_LOG_KEEP_HOURS}" in ''|*[!0-9]*) TM_LOG_KEEP_HOURS=2 ;; esac

SWEEP_HOME="${HOME}"
SWEEP_SIZE_DIRS=("用户缓存目录:${HOME}/Library/Caches")
[ -n "${CHROME_CLONE_ROOT}" ] && \
  SWEEP_SIZE_DIRS+=("Chrome 临时目录:${CHROME_CLONE_ROOT}")

# ═════════════════════════════════════════════════════════════════════════════
# 硬防线：各应用用户数据保护名单的并集
#   任何待加入清单的路径，其 basename 命中这里 → 直接拒绝。
#   追加六支旧脚本的保护项（公共基线在 sweep-common.sh）
# ═════════════════════════════════════════════════════════════════════════════
PROTECT_PATTERNS="${PROTECT_PATTERNS}
Extension Cookies
Extension Cookies-journal
Safe Browsing Cookies
Safe Browsing Cookies-journal
lemon_back_Cookies
lemon_back_Cookies-journal
Login Data For Account
Login Data For Account-journal
EncryptedBookmarks.bak
EncryptedBookmarks2
EncryptedBookmarks2.bak
lemon_back_History
lemon_back_Login Data
Sessions_Encrypted
Extensions
Extension State
Extension Rules
Extension Scripts
Local Extension Settings
Managed Extension Settings
Sync Extension Settings
Sync App Settings
Sync Data
Network Persistent State
TransportSecurity
ClientCertificates
trusted_vault.pb
passkey_enclave_state
MediaDeviceSalts
Safe Browsing
Web Applications
GCM Store
Account Web Data
Account Web Data-journal
Accounts
Collaboration
DataSharing
Device Bound Sessions
Device Bound Sessions-journal
Cookies-wal
avatars
kaccountsdk
account
hiddenfonts
fonts
extend_font
.config
recentfile_server
SystemData
SingletonLock
SingletonCookie
SingletonSocket
LOCK
keybindings.json
tasks.json
launch.json
snippets
profiles
chatSessions
chatEditingSessions
agent-host.db
agent-host-config.json
session.db
machineid
code.lock
languagepacks.json
argv.json
voiceprint_record
module_config_path.tv
module_config_path.tk
crash_count_down2
crash_count.log
XMagic
WWLink
XCast
StartUp
Timezone
Timeline
IM
imsdk_C.mmap2
canary.log.mmap3
wmp.log.mmap3
qimei.log.mmap3
filedelta.log.mmap3
"

# 整目录作为一条清单项时，额外递归检查内部是否藏着受保护文件
PROTECT_RECURSE_DIRS=("cef/cache" "Library/Caches/Google" "com.tencent.wecom" "code_sign_clone")

is_protected() {  # is_protected <路径> → 命中保护名单返回 0
  local comp line
  comp=$(basename "$1")
  # 活跃 mmap 句柄：任何 *.mmap2 / *.mmap3 一律不放行（日志组件的内存映射）
  case "${comp}" in
    *.mmap2|*.mmap3) return 0 ;;
  esac
  while IFS= read -r line; do
    [ -n "${line}" ] || continue
    [ "${comp}" = "${line}" ] && return 0
  done <<< "${PROTECT_PATTERNS}"
  return 1
}

# ═════════════════════════════════════════════════════════════════════════════
# 运行检测（测试模式下由 CACHE_SWEEP_RUNNING_APPS 控制）
# ═════════════════════════════════════════════════════════════════════════════
app_running() {  # app_running <chrome|vscode|cherry|wps|workbuddy|tencentmeeting|dsh|wechat|wxwork|welink|yuque>
  local key="${1:-}"
  if [ "${CACHE_SWEEP_TEST_MODE:-0}" = "1" ]; then
    case ",${CACHE_SWEEP_RUNNING_APPS:-}," in
      *",${key},"*) return 0 ;;
    esac
    return 1
  fi
  case "${key}" in
    chrome)   pgrep -f 'Google Chrome\.app' >/dev/null 2>&1 ;;
    vscode)   pgrep -f 'Visual Studio Code\.app' >/dev/null 2>&1 ;;
    cherry)   pgrep -f 'CherryStudio' >/dev/null 2>&1 ;;
    wps)      pgrep -f 'wpsoffice\.app' >/dev/null 2>&1 || pgrep -xq 'wpsoffice' 2>/dev/null ;;
    workbuddy) pgrep -f 'WorkBuddy\.app' >/dev/null 2>&1 ;;
    tencentmeeting) pgrep -f 'TencentMeeting\.app' >/dev/null 2>&1 ;;
    dsh)      pgrep -f 'DeepSeek Harness' >/dev/null 2>&1 ;;
    wechat)   pgrep -f 'WeChat\.app/Contents/MacOS/WeChat' >/dev/null 2>&1 ;;
    wxwork)   pgrep -f '/Contents/MacOS/UniWeCom' >/dev/null 2>&1 || \
              pgrep -f '企业微信\.app/Contents/MacOS/' >/dev/null 2>&1 || \
              pgrep -f 'WXWork\.app/Contents/MacOS/' >/dev/null 2>&1 || \
              pgrep -f 'WeCom\.app/Contents/MacOS/' >/dev/null 2>&1 ;;
    welink)   pgrep -f 'WeLinkMeeting\.app' >/dev/null 2>&1 ;;
    yuque)    pgrep -f '语雀\.app/Contents/MacOS/' >/dev/null 2>&1 ;;
    *)        return 1 ;;
  esac
}

declare -a SKIP_NOTES=()
skip_note() { SKIP_NOTES+=("$1"); }

# ═════════════════════════════════════════════════════════════════════════════
# 扫描函数：Chrome
# ═════════════════════════════════════════════════════════════════════════════
scan_chrome() {
  local sup="${CHROME_SUP}" cache="${CHROME_CACHE}"
  local -a PROFILES=()
  local -a PROFILE_TELEMETRY=(
    "AutofillAiModelCache" "Segmentation Platform" "optimization_guide_hint_cache_store"
    "Search Logos" "VideoDecodeStats" "WebrtcVideoStats"
    "Feature Engagement Tracker" "Translate Ranker Model"
    "chrome_cart_db" "commerce_subscription_db" "discount_infos_db"
    "discounts_db" "parcel_tracking_db"
  )
  local d pdir pname pd sub p i n_profiles
  for d in "${sup}/Default" "${sup}/Guest Profile" "${sup}/Profile "*; do
    [ -d "${d}" ] || continue
    if [ -f "${d}/Preferences" ] || [ -f "${d}/History" ] || [ -d "${d}/Local Storage" ]; then
      PROFILES+=("${d}")
    fi
  done
  n_profiles=${#PROFILES[@]}

  scan_step "Chrome 浏览缓存"
  for pdir in "${cache}"/*; do
    [ -d "${pdir}" ] || continue
    pname=$(basename "${pdir}")
    for sub in "Cache" "Code Cache" "Media Cache"; do
      add_target "Chrome · 浏览缓存" "${pdir}/${sub}" \
                 "Caches/Google/Chrome/${pname}/${sub}"
    done
  done

  scan_step "Chrome GPU/着色器缓存"
  for d in "GPUPersistentCache" "ShaderCache" "GrShaderCache" "GraphiteDawnCache"; do
    add_target "Chrome · GPU/着色器缓存" "${sup}/${d}"
  done
  i=0
  while [ "${i}" -lt "${n_profiles}" ]; do
    pd="${PROFILES[$i]}"
    pname=$(basename "${pd}")
    for sub in "GPUCache" "DawnWebGPUCache" "DawnGraphiteCache" "Shared Dictionary"; do
      add_target "Chrome · GPU/着色器缓存" "${pd}/${sub}" "Profile[${pname}] ${sub}"
    done
    i=$((i + 1))
  done

  scan_step "Chrome 组件升级缓存"
  for d in "component_crx_cache" "extensions_crx_cache" "Webstore Downloads"; do
    add_target "Chrome · 组件升级缓存" "${sup}/${d}"
  done

  scan_step "Chrome AI 模型缓存"
  for d in "screen_ai" "optimization_guide_model_store" "WasmTtsEngine" \
           "OptGuideOnDeviceModel" "OptGuideOnDeviceClassifierModel" \
           "OnDeviceHeadSuggestModel" "segmentation_platform"; do
    add_target "Chrome · AI 模型缓存" "${sup}/${d}" \
               "${d}（Chrome 需要时自动重新下载）"
  done

  scan_step "Chrome 崩溃报告/遥测"
  for d in "Crashpad/completed" "Crashpad/pending" "Crashpad/attachments"; do
    add_target "Chrome · 崩溃报告/遥测" "${sup}/${d}"
  done
  add_target "Chrome · 崩溃报告/遥测" "${sup}/BrowserMetrics"
  add_target "Chrome · 崩溃报告/遥测" "${sup}/BrowserMetrics-spare.pma"
  add_target "Chrome · 崩溃报告/遥测" "${sup}/CrashpadMetrics-active.pma" \
             "CrashpadMetrics-active.pma（崩溃指标活动快照，重启重建）"

  scan_step "Chrome 实验种子/组件"
  for d in "VariationsSeed" "VariationsSeedV2" "VariationsSafeSeedV2" "Variations" \
           "ZxcvbnData" "CertificateRevocation" "SSLErrorAssistant" \
           "Subresource Filter" "MEIPreload" "OriginTrials" \
           "OptGuidePredictionModels" "OptimizationGuideModelsManifest" \
           "OptimizationHints" "Crowd Deny" "PKIMetadata" \
           "PrivacySandboxAttestationsPreloaded" "SafetyTips" "FileTypePolicies" \
           "FirstPartySetsPreloaded" "first_party_sets.db" "first_party_sets.db-journal"; do
    add_target "Chrome · 实验种子/组件" "${sup}/${d}" \
               "${d}（实验数据/安全组件，Chrome 按需重新下载）"
  done

  scan_step "Chrome 隐私痕迹"
  i=0
  while [ "${i}" -lt "${n_profiles}" ]; do
    pd="${PROFILES[$i]}"
    pname=$(basename "${pd}")
    for sub in "DIPS" "DIPS-wal" "Reporting and NEL"; do
      add_target "Chrome · 隐私痕迹" "${pd}/${sub}" \
                 "Profile[${pname}] ${sub}（滚动指纹/网络上报痕迹）"
    done
    i=$((i + 1))
  done

  scan_step "Chrome profile 遥测数据"
  i=0
  while [ "${i}" -lt "${n_profiles}" ]; do
    pd="${PROFILES[$i]}"
    pname=$(basename "${pd}")
    for sub in "${PROFILE_TELEMETRY[@]}"; do
      add_target "Chrome · profile 遥测/可重建" "${pd}/${sub}" \
                 "Profile[${pname}] ${sub}（按需重建）"
    done
    i=$((i + 1))
  done

  scan_step "Chrome 旧日志"
  i=0
  while [ "${i}" -lt "${n_profiles}" ]; do
    pd="${PROFILES[$i]}"
    pname=$(basename "${pd}")
    add_target "Chrome · 旧日志" "${pd}/LOG.old" "Profile[${pname}] LOG.old"
    add_target "Chrome · 旧日志" "${pd}/Session Storage/LOG.old" \
               "Profile[${pname}] Session Storage/LOG.old"
    i=$((i + 1))
  done

  scan_step "Chrome Updater 缓存"
  add_target "Chrome · Updater 缓存" "${HOME}/Library/Caches/com.google.GoogleUpdater" \
             "com.google.GoogleUpdater（升级器临时缓存）"
  scan_step "Chrome DS_Store"
  local -a ds_files=()
  local f
  while IFS= read -r f; do
    [ -n "${f}" ] || continue
    ds_files+=("${f}")
  done < <(find "${sup}" "${cache}" -maxdepth 3 -name '.DS_Store' -type f 2>/dev/null)
  if [ "${#ds_files[@]}" -gt 0 ]; then
    add_group "Chrome · DS_Store" ".DS_Store（${#ds_files[@]} 个）" \
              "$(kb_of_multi "${ds_files[@]}")" "${ds_files[@]}"
  fi
}

# ═════════════════════════════════════════════════════════════════════════════
# 扫描函数：VS Code
# ═════════════════════════════════════════════════════════════════════════════
scan_vscode() {
  local vs="${VSCODE_HOME}"
  local d part pname p f dname newest_log m
  local -a web_cs=() privacy_dirs=() log_dirs=() crash_paths=() clp_dirs=() misc_files=()

  scan_step "VS Code 渲染与 GPU 缓存"
  for d in "Cache" "Code Cache" "GPUCache" "DawnWebGPUCache" "DawnGraphiteCache" \
           "Shared Dictionary"; do
    add_target "VS Code · 渲染与 GPU 缓存" "${vs}/${d}"
  done

  scan_step "VS Code 字节码与下载缓存"
  for d in "CachedData" "CachedExtensionVSIXs" "CachedProfilesData" "CachedConfigurations"; do
    add_target "VS Code · 字节码与下载缓存" "${vs}/${d}"
  done

  scan_step "VS Code Partitions 缓存"
  for part in "${vs}/Partitions"/*/; do
    [ -d "${part}" ] || continue
    pname=$(basename "${part}")
    for d in "Cache" "Code Cache" "GPUCache" "DawnWebGPUCache" "DawnGraphiteCache" \
             "Shared Dictionary"; do
      add_target "VS Code · Partitions 浏览缓存" "${part%/}/${d}" \
                 "Partitions/${pname}/${d}"
    done
  done

  scan_step "VS Code Webview CacheStorage"
  for d in "${vs}/WebStorage"/*/CacheStorage; do
    [ -e "${d}" ] || continue
    [ -n "$(ls -A "${d}" 2>/dev/null | head -1)" ] || continue
    web_cs+=("${d}")
  done
  if [ "${#web_cs[@]}" -gt 0 ]; then
    add_group "VS Code · Webview CacheStorage" \
              "WebStorage/<origin>/CacheStorage（${#web_cs[@]} 个 origin）" \
              "$(kb_of_multi "${web_cs[@]}")" "${web_cs[@]}"
  fi

  scan_step "VS Code 隐私追踪残留"
  for d in InterestGroups "Trust Tokens" "Trust Tokens-journal" \
           "DIPS" "DIPS-journal" "DIPS-wal" \
           "SharedStorage" "SharedStorage-wal" "SharedStorage-journal"; do
    p="${vs}/${d}"
    [ -e "${p}" ] || continue
    privacy_dirs+=("${p}")
  done
  for part in "${vs}/Partitions"/*/; do
    [ -d "${part}" ] || continue
    for d in InterestGroups "Trust Tokens" "Trust Tokens-journal" \
             "DIPS" "DIPS-journal" "DIPS-wal" \
             "SharedStorage" "SharedStorage-wal" "SharedStorage-journal"; do
      p="${part%/}/${d}"
      [ -e "${p}" ] || continue
      privacy_dirs+=("${p}")
    done
  done
  if [ "${#privacy_dirs[@]}" -gt 0 ]; then
    add_group "VS Code · 隐私追踪残留" \
              "InterestGroups/TrustTokens/DIPS/SharedStorage（${#privacy_dirs[@]} 处）" \
              "$(kb_of_multi "${privacy_dirs[@]}")" "${privacy_dirs[@]}"
  fi

  scan_step "VS Code 会话日志"
  newest_log=""
  if [ -d "${vs}/logs" ]; then
    for d in "${vs}/logs"/*/; do
      [ -d "${d}" ] || continue
      dname=$(basename "${d%/}")
      case "${dname}" in
        [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]T[0-9][0-9][0-9][0-9][0-9][0-9]) ;;
        *) continue ;;
      esac
      [ -z "${newest_log}" ] && newest_log="${dname}"
      if [ "${dname}" \> "${newest_log}" ]; then newest_log="${dname}"; fi
    done
    for d in "${vs}/logs"/*/; do
      [ -d "${d}" ] || continue
      dname=$(basename "${d%/}")
      case "${dname}" in
        [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]T[0-9][0-9][0-9][0-9][0-9][0-9]) ;;
        *) continue ;;
      esac
      [ "${dname}" = "${newest_log}" ] && continue
      m=$(stat -f '%m' "${d%/}" 2>/dev/null || echo "${now}")
      case "${m}" in ''|*[!0-9]*) m="${now}" ;; esac
      [ "$(( now - m ))" -lt "$(( VSCODE_LOG_COOLDOWN_MIN * 60 ))" ] && continue
      log_dirs+=("${d%/}")
    done
  fi
  if [ "${#log_dirs[@]}" -gt 0 ]; then
    add_group "VS Code · 会话日志" \
              "logs/ 历史会话日志（${#log_dirs[@]} 场，最新一场与 ${VSCODE_LOG_COOLDOWN_MIN} 分钟内的保留）" \
              "$(kb_of_multi "${log_dirs[@]}")" "${log_dirs[@]}"
  fi

  scan_step "VS Code 崩溃转储"
  for d in completed new pending attachments; do
    p="${vs}/Crashpad/${d}"
    [ -d "${p}" ] || continue
    [ -n "$(ls -A "${p}" 2>/dev/null | head -1)" ] && crash_paths+=("${p}")
  done
  while IFS= read -r f; do
    [ -n "${f}" ] || continue
    crash_paths+=("${f}")
  done < <(find "${vs}/crash-logs/workspaces" -maxdepth 2 \
           -name '.processed-crashes.json' -type f 2>/dev/null)
  if [ "${#crash_paths[@]}" -gt 0 ]; then
    add_group "VS Code · 崩溃转储" "Crashpad / crash-logs 崩溃记录（${#crash_paths[@]} 处）" \
              "$(kb_of_multi "${crash_paths[@]}")" "${crash_paths[@]}"
  fi

  scan_step "VS Code 语言包译文缓存"
  for d in "${vs}/clp"/*/; do
    [ -d "${d}" ] || continue
    clp_dirs+=("${d%/}")
  done
  if [ "${#clp_dirs[@]}" -gt 0 ]; then
    add_group "VS Code · 语言包译文缓存" "clp/ 语言包译文缓存（${#clp_dirs[@]} 个语言）" \
              "$(kb_of_multi "${clp_dirs[@]}")" "${clp_dirs[@]}"
  fi

  scan_step "VS Code 系统级缓存"
  add_target "VS Code · 系统级缓存" "${HOME}/Library/Caches/com.microsoft.VSCode"
  add_target "VS Code · 系统级缓存" "${HOME}/Library/Caches/com.microsoft.VSCode.ShipIt"

  scan_step "VS Code 杂项小文件"
  [ -f "${vs}/Session Storage/LOG.old" ] && \
    misc_files+=("${vs}/Session Storage/LOG.old")
  while IFS= read -r f; do
    [ -n "${f}" ] || continue
    misc_files+=("${f}")
  done < <(find "${vs}" -maxdepth 3 -name '.DS_Store' -type f 2>/dev/null)
  if [ "${#misc_files[@]}" -gt 0 ]; then
    add_group "VS Code · 杂项小文件" "LOG.old / .DS_Store（${#misc_files[@]} 个）" \
              "$(kb_of_multi "${misc_files[@]}")" "${misc_files[@]}"
  fi
}

# ═════════════════════════════════════════════════════════════════════════════
# 扫描函数：Cherry Studio
# ═════════════════════════════════════════════════════════════════════════════
scan_cherry() {
  local cs="${CS_HOME}"
  local d part pname p f
  local -a privacy_dirs=() log_files=() crash_dirs=() misc_files=()

  scan_step "Cherry Studio 渲染缓存"
  for d in "Cache" "Code Cache" "GPUCache" "DawnWebGPUCache" "DawnGraphiteCache" \
           "Shared Dictionary"; do
    add_target "Cherry Studio · Electron 渲染缓存" "${cs}/${d}"
  done

  scan_step "Cherry Studio 内置浏览器缓存"
  for part in "${cs}/Partitions"/*/; do
    [ -d "${part}" ] || continue
    pname=$(basename "${part}")
    for d in "Cache" "Code Cache" "GPUCache" "DawnWebGPUCache" "DawnGraphiteCache" \
             "Shared Dictionary"; do
      add_target "Cherry Studio · 内置浏览器缓存" "${part%/}/${d}" \
                 "Partitions/${pname}/${d}"
    done
  done

  scan_step "Cherry Studio 隐私追踪残留"
  for d in "${cs}/InterestGroups" "${cs}/Trust Tokens" "${cs}/Trust Tokens-journal" \
           "${cs}/DIPS" "${cs}/DIPS-journal" "${cs}/DIPS-wal" \
           "${cs}/SharedStorage" "${cs}/SharedStorage-wal" "${cs}/SharedStorage-journal"; do
    [ -e "${d}" ] || continue
    privacy_dirs+=("${d}")
  done
  for part in "${cs}/Partitions"/*/; do
    [ -d "${part}" ] || continue
    for d in "InterestGroups" "Trust Tokens" "Trust Tokens-journal" \
             "DIPS" "DIPS-journal" "DIPS-wal" \
             "SharedStorage" "SharedStorage-wal" "SharedStorage-journal"; do
      p="${part%/}/${d}"
      [ -e "${p}" ] || continue
      privacy_dirs+=("${p}")
    done
  done
  if [ "${#privacy_dirs[@]}" -gt 0 ]; then
    add_group "Cherry Studio · 隐私追踪残留" \
              "InterestGroups/TrustTokens/DIPS/SharedStorage（${#privacy_dirs[@]} 处）" \
              "$(kb_of_multi "${privacy_dirs[@]}")" "${privacy_dirs[@]}"
  fi

  scan_step "Cherry Studio 历史日志"
  if [ -d "${cs}/logs" ]; then
    while IFS= read -r f; do
      [ -n "${f}" ] || continue
      log_files+=("${f}")
    done < <(find "${cs}/logs" -maxdepth 1 -type f \( \
               -name 'app.[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9].log' -o \
               -name 'app-error.[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9].log' -o \
               -name '.*-audit.json' \) 2>/dev/null \
             ! -name "app.${today}.log" ! -name "app-error.${today}.log")
  fi
  if [ "${#log_files[@]}" -gt 0 ]; then
    add_group "Cherry Studio · 历史日志" "logs/ 历史日志（${#log_files[@]} 个，今天的保留）" \
              "$(kb_of_multi "${log_files[@]}")" "${log_files[@]}"
  fi

  scan_step "Cherry Studio 崩溃转储"
  for d in completed new pending attachments; do
    p="${cs}/Crashpad/${d}"
    [ -d "${p}" ] || continue
    [ -n "$(ls -A "${p}" 2>/dev/null | head -1)" ] && crash_dirs+=("${p}")
  done
  if [ "${#crash_dirs[@]}" -gt 0 ]; then
    add_group "Cherry Studio · 崩溃转储" "Crashpad 崩溃转储（${#crash_dirs[@]} 个非空子目录）" \
              "$(kb_of_multi "${crash_dirs[@]}")" "${crash_dirs[@]}"
  fi

  scan_step "Cherry Studio 杂项小文件"
  [ -f "${cs}/Session Storage/LOG.old" ] && misc_files+=("${cs}/Session Storage/LOG.old")
  while IFS= read -r f; do
    [ -n "${f}" ] || continue
    misc_files+=("${f}")
  done < <(find "${cs}" -maxdepth 2 -name '.DS_Store' -type f 2>/dev/null)
  if [ "${#misc_files[@]}" -gt 0 ]; then
    add_group "Cherry Studio · 杂项小文件" "LOG.old / .DS_Store（${#misc_files[@]} 个）" \
              "$(kb_of_multi "${misc_files[@]}")" "${misc_files[@]}"
  fi
}

# ═════════════════════════════════════════════════════════════════════════════
# 扫描函数：WPS
# ═════════════════════════════════════════════════════════════════════════════
wps_add_rel() {  # wps_add_rel <类别> <相对 Data 的路径> [后缀说明]
  local cat="$1"
  local rel="$2"
  local note="${3:-}"
  local path="${WPS_DATA}/${rel}"
  [ -e "${path}" ] || return 0
  _add "${cat}" "${rel}${note}" "$(kb_of "${path}")" 0 "${path}"
}

scan_wps() {
  local wps_data="${WPS_DATA}"
  local addons_data="${wps_data}/.kingsoft/wps/addons/data"
  local addons_pool="${wps_data}/.kingsoft/wps/addons/pool"
  local wk="${wps_data}/Library/WebKit/WebsiteData"
  local plat pname biz sub prof gc f
  local -a ds_files=()

  scan_step "WPS CEF 内核缓存"
  if [ -d "${addons_data}" ]; then
    for plat in "${addons_data}"/*; do
      [ -d "${plat}" ] || continue
      pname=$(basename "${plat}")
      for biz in "${plat}/cef/cache"/*; do
        [ -d "${biz}" ] || continue
        for sub in "Cache" "Code Cache" "GPUCache" "DawnWebGPUCache" "DawnGraphiteCache" \
                   "Shared Dictionary" "Media Cache"; do
          [ -d "${biz}/${sub}" ] && \
            wps_add_rel "WPS · CEF 内核缓存" \
              ".kingsoft/wps/addons/data/${pname}/cef/cache/$(basename "${biz}")/${sub}"
        done
      done
      for prof in "${plat}/cef/wpsplus" "${plat}/cef/kappconnectivity" \
                  "${plat}/cef/kwebaireference" "${plat}/cef/kwebdoccloudsync" \
                  "${plat}/cef/ktaskpanelcopilot" "${plat}/cef/klingxidockpanel" \
                  "${plat}/promeapps/cookie" "${plat}/promebrowser/cookie"; do
        [ -d "${prof}" ] || continue
        for sub in "Cache" "Code Cache" "GPUCache" "ShaderCache"; do
          [ -d "${prof}/${sub}" ] && \
            wps_add_rel "WPS · CEF 内核缓存" \
              "${prof#"${wps_data}"/}/${sub}"
        done
      done
      [ -d "${plat}/promebrowser/cache" ] && \
        wps_add_rel "WPS · CEF 内核缓存" \
          "${plat#"${wps_data}"/.kingsoft/wps/addons/data}/../promebrowser/cache"
      gc="${plat}/cef/globalcache"
      [ -d "${gc}" ] || continue
      for sub in "Cache" "Code Cache" "GPUCache" "Visited Links"; do
        [ -d "${gc}/${sub}" ] && \
          wps_add_rel "WPS · CEF 内核缓存" \
            ".kingsoft/wps/addons/data/${pname}/cef/globalcache/${sub}"
      done
    done
  fi

  scan_step "WPS 插件升级缓存"
  if [ -d "${addons_pool}" ]; then
    wps_add_rel "WPS · 插件升级缓存" ".kingsoft/wps/addons/pool" \
               "（已下载的插件安装包，WPS 按需重新下载）"
  fi

  scan_step "WPS 运行日志"
  wps_add_rel "WPS · 运行日志" "Library/Application Support/Kingsoft/office6/log" \
             "（wpscloudsvr 云服务日志通常最大）"
  wps_add_rel "WPS · 运行日志" ".local/share/Kingsoft/offlinelog" "（离线埋点日志）"

  scan_step "WPS 崩溃备份"
  wps_add_rel "WPS · 崩溃备份" ".kingsoft/office6/kccsdkbak" "（崩溃 SDK 备份）"
  wps_add_rel "WPS · 崩溃备份" "tmp/kccsdkbak" "（崩溃 SDK 备份 tmp 副本）"
  wps_add_rel "WPS · 崩溃备份" "Library/Application Support/CrashReporter"

  scan_step "WPS 在线素材缓存"
  wps_add_rel "WPS · 在线素材缓存" ".kingsoft/office6/data/onlinegradient" "（运营推广图）"
  wps_add_rel "WPS · 在线素材缓存" ".kingsoft/office6/docerFonts/cache" "（稻壳字体缓存）"
  wps_add_rel "WPS · 在线素材缓存" ".kingsoft/office6/mediacache"
  wps_add_rel "WPS · 在线素材缓存" \
             "Library/Application Support/Kingsoft/office6/wpsassist/onlinetemplates" \
             "（在线模板缓存，按需重新下载）"
  wps_add_rel "WPS · 在线素材缓存" "tmp/photo_cache"
  wps_add_rel "WPS · 在线素材缓存" "tmp/picnewprivilege"

  scan_step "WPS 网页统计痕迹"
  for sub in "ResourceLoadStatistics" "SearchHistory" "MediaKeys" "MediaKeysHashSalts" \
             "DeviceIdHashSalts" "ResourceMonitorThrottler"; do
    [ -d "${wk}/${sub}" ] && \
      _add "WPS · 网页统计痕迹" "Library/WebKit/WebsiteData/${sub}" \
        "$(kb_of "${wk}/${sub}")" 0 "${wk}/${sub}"
  done

  scan_step "WPS 杂项小文件"
  wps_add_rel "WPS · 杂项小文件" ".kingsoft/office6/data/kpdfbackendclient" "（PDF 缩略图缓存）"
  [ -d "${wps_data}/tmp/wps-cong" ] && \
    _add "WPS · 杂项小文件" "tmp/wps-cong/（HTML 转存图片残留）" \
      "$(kb_of "${wps_data}/tmp/wps-cong")" 0 "${wps_data}/tmp/wps-cong"
  while IFS= read -r f; do
    [ -n "${f}" ] || continue
    ds_files+=("${f}")
  done < <(find "${wps_data}" -maxdepth 4 -name '.DS_Store' -type f 2>/dev/null)
  if [ "${#ds_files[@]}" -gt 0 ]; then
    add_group "WPS · 杂项小文件" ".DS_Store（${#ds_files[@]} 个）" \
              "$(kb_of_multi "${ds_files[@]}")" "${ds_files[@]}"
  fi

  scan_step "WPS 容器外缓存"
  add_target "WPS · 容器外缓存" "${HOME}/Library/Caches/com.kingsoft.wpsoffice.mac" \
             "~/Library/Caches/com.kingsoft.wpsoffice.mac（系统级缓存）"
  add_target "WPS · 容器外缓存" \
             "${HOME}/Library/Saved Application State/com.kingsoft.wpsoffice.mac.savedState" \
             "~/Library/Saved Application State/...savedState（窗口状态残留）"
}

# ═════════════════════════════════════════════════════════════════════════════
# 扫描函数：WorkBuddy
# ═════════════════════════════════════════════════════════════════════════════
scan_workbuddy() {
  local wb="${WB_HOME}" ws="${WB_WORKSPACES}"
  local d f b day dayname dayfmt pid pidlabel pname newest age_min m dname fname fdate
  local has_center live_total=0
  local -a files=() ds_files=() sub_dated=() perf_files=() crash_files=() audit_files=()
  local -a empty_dirs=()
  scan_step "WorkBuddy 历史日期日志"
  for d in "${wb}"/logs/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]; do
    [ -d "${d}" ] || continue
    [ "$(basename "${d}")" = "${today}" ] && continue
    add_target "WorkBuddy · 历史日期日志" "${d}"
  done

  scan_step "WorkBuddy 轮转旧日志"
  for f in "${wb}"/logs/*.old.log; do
    [ -f "${f}" ] || continue
    add_target "WorkBuddy · 轮转旧日志" "${f}"
  done

  scan_step "WorkBuddy 过期零碎日志"
  for f in connector-oauth-debug.log file-domain-service.log debug.log \
           legacy-autolaunch-cleaner.log; do
    add_target "WorkBuddy · 过期零碎日志" "${wb}/logs/${f}"
  done

  scan_step "WorkBuddy 沙箱会话日志"
  local sb_root="${wb}/logs/sandbox"
  if [ -d "${sb_root}" ]; then
    for day in "${sb_root}"/[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]; do
      [ -d "${day}" ] || continue
      dayname=$(basename "${day}")
      dayfmt="${dayname:0:4}-${dayname:4:2}-${dayname:6:2}"
      if [ "${dayfmt}" != "${today}" ]; then
        add_target "WorkBuddy · 历史沙箱会话" "${day}"
        continue
      fi
      for pid in $(ls "${day}" 2>/dev/null \
                   | sed -nE 's/^sandbox_(center_)?([0-9]+)(\.mmap3|_[0-9]+\.log)$/\2/p' \
                   | sort -un); do
        files=()
        has_center=0
        while IFS= read -r f; do
          [ -n "${f}" ] || continue
          files+=("${day}/${f}")
          case "${f}" in sandbox_center_*) has_center=1 ;; esac
        done < <(ls "${day}" 2>/dev/null | grep -E "^sandbox_(center_)?${pid}(\.mmap3|_[0-9]+\.log)$")
        [ "${#files[@]}" -gt 0 ] || continue
        proc_alive "${pid}" && continue
        newest=$(stat -f '%m' "${files[@]}" 2>/dev/null | sort -rn | head -1)
        if [ -n "${newest}" ]; then
          [ "$(( (now - newest) / 60 ))" -lt "${SANDBOX_COOLDOWN_MIN}" ] && continue
        fi
        if [ "${has_center}" -eq 1 ]; then
          pidlabel="pid=${pid}(center)"
        else
          pidlabel="pid=${pid}"
        fi
        add_group "WorkBuddy · 已结束沙箱会话" \
                  "logs/sandbox/${dayname}  ${pidlabel}（${#files[@]} 个文件）" \
                  "$(kb_of_multi "${files[@]}")" "${files[@]}"
      done
    done
  fi

  scan_step "WorkBuddy 闲置 traces"
  for d in "${wb}"/traces/*/; do
    [ -d "${d}" ] || continue
    m=$(stat -f '%m' "${d%/}" 2>/dev/null || echo "${now}")
    age_min=$(( (now - m) / 60 ))
    [ "${age_min}" -lt "${TRACE_MAX_AGE_MIN}" ] && continue
    add_target "WorkBuddy · 闲置 traces" "${d%/}" "traces/$(basename "${d}")/（闲置 ${age_min} 分钟）"
  done

  scan_step "WorkBuddy 缓存/冗余目录"
  for d in skills-marketplace connectors-marketplace cache file-tree-manifests \
           shell-snapshots; do
    add_target "WorkBuddy · 缓存/冗余目录" "${wb}/${d}"
  done

  scan_step "WorkBuddy Electron 渲染缓存"
  for d in "Cache" "Code Cache" "GPUCache" "DawnWebGPUCache" "DawnGraphiteCache" \
           "Shared Dictionary"; do
    add_target "WorkBuddy · Electron 渲染缓存" "${wb}/app/session/${d}"
  done

  scan_step "WorkBuddy 过期记忆备份"
  for d in "${wb}"/backup-memory-*; do
    [ -d "${d}" ] || continue
    add_target "WorkBuddy · 过期记忆备份" "${d}"
  done

  scan_step "WorkBuddy 散落 .DS_Store"
  while IFS= read -r f; do
    [ -n "${f}" ] || continue
    ds_files+=("${f}")
  done < <(find "${wb}" -maxdepth 3 -name '.DS_Store' -type f 2>/dev/null)
  if [ "${#ds_files[@]}" -gt 0 ]; then
    add_group "WorkBuddy · 散落 .DS_Store" "散落 .DS_Store（${#ds_files[@]} 个）" \
              "$(kb_of_multi "${ds_files[@]}")" "${ds_files[@]}"
  fi

  scan_step "WorkBuddy logs 子目录过期日志"
  for f in "${wb}"/logs/update/update-[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9].log \
           "${wb}"/logs/migration/migration-[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9].log \
           "${wb}"/logs/startup/startup-[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9].log; do
    [ -f "${f}" ] || continue
    case "${f}" in
      *update-*)    fdate="${f##*update-}";    fdate="${fdate%.log}"; fdate="${fdate:0:4}-${fdate:4:2}-${fdate:6:2}" ;;
      *migration-*) fdate="${f##*migration-}"; fdate="${fdate%.log}"; fdate="${fdate:0:4}-${fdate:4:2}-${fdate:6:2}" ;;
      *startup-*)   fdate="${f##*startup-}";   fdate="${fdate%.log}" ;;
    esac
    [ "${fdate}" = "${today}" ] && continue
    sub_dated+=("${f}")
  done
  if [ "${#sub_dated[@]}" -gt 0 ]; then
    add_group "WorkBuddy · 过期子目录日志" \
              "logs/{update,migration,startup}/ 过期日志（${#sub_dated[@]} 个，今天的保留）" \
              "$(kb_of_multi "${sub_dated[@]}")" "${sub_dated[@]}"
  fi

  scan_step "WorkBuddy perf 闲置采样"
  while IFS= read -r f; do
    [ -n "${f}" ] || continue
    m=$(stat -f '%m' "${f}" 2>/dev/null || echo "${now}")
    [ "$(( (now - m) / 60 ))" -lt "${PERF_MAX_AGE_MIN}" ] && continue
    perf_files+=("${f}")
  done < <(find "${wb}/logs/perf" -maxdepth 1 -type f -name 'worker-startup-*.jsonl' 2>/dev/null)
  if [ "${#perf_files[@]}" -gt 0 ]; then
    add_group "WorkBuddy · perf 闲置采样" \
              "logs/perf/ 性能采样（${#perf_files[@]} 个，闲置 ≥$(( PERF_MAX_AGE_MIN / 60 )) 小时）" \
              "$(kb_of_multi "${perf_files[@]}")" "${perf_files[@]}"
  fi

  scan_step "WorkBuddy 过期崩溃报告"
  while IFS= read -r f; do
    [ -n "${f}" ] || continue
    m=$(stat -f '%m' "${f}" 2>/dev/null || echo "${now}")
    [ "$(( (now - m) / 60 ))" -lt "${CRASHLOG_MAX_AGE_MIN}" ] && continue
    crash_files+=("${f}")
  done < <(find "${wb}/logs/Crash-Log" -maxdepth 1 -type f -name 'crash-report-*.json' 2>/dev/null)
  if [ "${#crash_files[@]}" -gt 0 ]; then
    add_group "WorkBuddy · 过期崩溃报告" \
              "logs/Crash-Log/ 崩溃报告（${#crash_files[@]} 个，闲置 ≥$(( CRASHLOG_MAX_AGE_MIN / 1440 )) 天）" \
              "$(kb_of_multi "${crash_files[@]}")" "${crash_files[@]}"
  fi

  scan_step "WorkBuddy 过期审计日志"
  for f in "${wb}"/audit-log/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]*.jsonl; do
    [ -f "${f}" ] || continue
    fname=$(basename "${f}")
    [ "${fname:0:10}" = "${today}" ] && continue
    audit_files+=("${f}")
  done
  if [ "${#audit_files[@]}" -gt 0 ]; then
    add_group "WorkBuddy · 过期审计日志" \
              "audit-log/ 过期审计日志（${#audit_files[@]} 个，今天的保留）" \
              "$(kb_of_multi "${audit_files[@]}")" "${audit_files[@]}"
  fi

  scan_step "WorkBuddy 空会话目录"
  if [ -d "${ws}" ]; then
    for d in "${ws}"/*; do
      [ -e "${d}" ] || continue
      [ -d "${d}" ] || continue
      [ -L "${d}" ] && continue
      case "$(basename "${d}")" in
        [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]-[0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;;
        *) continue ;;
      esac
      if [ -n "$(ls -A "${d}" 2>/dev/null | head -1)" ]; then
        continue
      fi
      m=$(stat -f '%m' "${d}" 2>/dev/null || echo "${now}")
      if [ "$(( (now - m) / 60 ))" -lt "${EMPTY_SESSION_COOLDOWN_MIN}" ]; then
        continue
      fi
      empty_dirs+=("${d}")
    done
  fi
  if [ "${#empty_dirs[@]}" -gt 0 ]; then
    add_group_keep0 "WorkBuddy · 空会话目录" \
      "会话工作目录空目录（${#empty_dirs[@]} 个，不占空间）" \
      "$(kb_of_multi "${empty_dirs[@]}")" "${empty_dirs[@]}"
  fi

  # 活跃日志仅统计、不清理（沿用旧 workbuddy-sweep 的口径）
  for f in daemon.log main.log renderer.log mcp-apps-diag.log file-service.log AppStartup.log; do
    [ -f "${wb}/logs/${f}" ] || continue
    live_total=$((live_total + $(kb_of "${wb}/logs/${f}")))
  done
  WB_LIVE_LOG_KB="${live_total}"
}

# ═════════════════════════════════════════════════════════════════════════════
# 扫描函数：腾讯会议
# ═════════════════════════════════════════════════════════════════════════════
scan_tencent() {
  local f b stem ts rest d h inner p
  local -a log_files=() im_logs=() pkg_done=() tmp_paths=()
  local newest_im_date="" LOG_CUTOFF="" skipped_logs=0 pkg_pending_count=0

  _cutoff_raw=$(date -v-"${TM_LOG_KEEP_HOURS}"H +%Y%m%d%H 2>/dev/null) || _cutoff_raw=""
  LOG_CUTOFF="${_cutoff_raw}"

  scan_step "腾讯会议 运行日志"
  if [ -d "${TM_LOGS}" ] && [ -n "${LOG_CUTOFF}" ]; then
    for f in "${TM_LOGS}"/*; do
      [ -f "${f}" ] || continue
      b=$(basename "${f}")
      case "${b}" in
        *.log.zip) stem="${b%.log.zip}" ;;
        *.log)     stem="${b%.log}" ;;
        *)         skipped_logs=$((skipped_logs + 1)); continue ;;
      esac
      ts="${stem##*_}"
      case "${ts}" in
        [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]) ;;
        *) skipped_logs=$((skipped_logs + 1)); continue ;;
      esac
      [ "${ts}" \< "${LOG_CUTOFF}" ] || continue
      log_files+=("${f}")
    done
  fi
  if [ "${#log_files[@]}" -gt 0 ]; then
    add_group "腾讯会议 · 运行日志" \
              "Global/Logs 历史运行日志（${#log_files[@]} 份，最近 ${TM_LOG_KEEP_HOURS} 小时的保留）" \
              "$(kb_of_multi "${log_files[@]}")" "${log_files[@]}"
  fi

  scan_step "腾讯会议 IM 日志"
  if [ -d "${TM_LOGS}/im" ]; then
    for f in "${TM_LOGS}/im"/*.xlog; do
      [ -f "${f}" ] || continue
      b=$(basename "${f}")
      case "${b}" in imsdk_C_*) rest="${b#imsdk_C_}" ;; *) continue ;; esac
      d="${rest%%-*}"
      case "${d}" in [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]) ;; *) continue ;; esac
      if [ -z "${newest_im_date}" ] || [ "${d}" \> "${newest_im_date}" ]; then
        newest_im_date="${d}"
      fi
    done
    for f in "${TM_LOGS}/im"/*.xlog; do
      [ -f "${f}" ] || continue
      b=$(basename "${f}")
      case "${b}" in imsdk_C_*) rest="${b#imsdk_C_}" ;; *) continue ;; esac
      d="${rest%%-*}"
      case "${d}" in [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]) ;; *) continue ;; esac
      [ "${d}" = "${newest_im_date}" ] && continue
      im_logs+=("${f}")
    done
  fi
  if [ "${#im_logs[@]}" -gt 0 ]; then
    add_group "腾讯会议 · IM 日志" \
              "Global/Logs/im 历史归档（${#im_logs[@]} 份，最新一份保留）" \
              "$(kb_of_multi "${im_logs[@]}")" "${im_logs[@]}"
  fi

  scan_step "腾讯会议 已解压资源包"
  if [ -d "${TM_PKG}" ]; then
    for f in "${TM_PKG}"/*.zip; do
      [ -f "${f}" ] || continue
      h=$(basename "${f}" .zip)
      if [ -d "${TM_RES}/${h}" ] || [ -d "${TM_AUDIO}/${h}" ]; then
        pkg_done+=("${f}")
        continue
      fi
      inner=$(unzip -Z1 "${f}" 2>/dev/null | head -1)
      inner="${inner%.zip}"
      if [ -n "${inner}" ] && \
         { [ -d "${TM_RES}/${inner}" ] || [ -d "${TM_AUDIO}/${inner}" ]; }; then
        pkg_done+=("${f}")
      else
        pkg_pending_count=$((pkg_pending_count + 1))
      fi
    done
  fi
  if [ "${#pkg_done[@]}" -gt 0 ]; then
    add_group "腾讯会议 · 已解压资源包" \
              "DynamicResourcePackage 已解压的下载包（${#pkg_done[@]} 个，资源本体已就位）" \
              "$(kb_of_multi "${pkg_done[@]}")" "${pkg_done[@]}"
  fi

  scan_step "腾讯会议 WebKit/HTTP 缓存"
  add_target "腾讯会议 · WebKit/HTTP 缓存" "${HOME}/Library/Caches/com.tencent.meeting"
  add_target "腾讯会议 · WebKit/HTTP 缓存" \
             "${HOME}/Library/Caches/com.tencent.meeting.services.wmexternal"

  scan_step "腾讯会议 容器临时缓存"
  for d in "Temp" "Data" "audio_detect_record"; do
    p="${TM_HOME}/Caches/${d}"
    [ -e "${p}" ] || continue
    tmp_paths+=("${p}")
  done
  if [ "${#tmp_paths[@]}" -gt 0 ]; then
    add_group "腾讯会议 · 容器临时缓存" \
              "Caches/ 容器临时文件（${#tmp_paths[@]} 处）" \
              "$(kb_of_multi "${tmp_paths[@]}")" "${tmp_paths[@]}"
  fi

  scan_step "腾讯会议 头像与崩溃上报"
  add_target "腾讯会议 · 头像与崩溃上报" "${TM_DATA}/Avatars"
  add_target "腾讯会议 · 头像与崩溃上报" \
             "${HOME}/Library/Application Support/com.tencent.meeting/com.tencent.bugly"

  TM_SKIPPED_LOGS="${skipped_logs}"
  TM_PKG_PENDING="${pkg_pending_count}"
  TM_NOTE_READY=1
}

# ═════════════════════════════════════════════════════════════════════════════
# 扫描函数：通用低风险缓存 / 日志 / 残留
# ═════════════════════════════════════════════════════════════════════════════
scan_generic() {
  local d base refs pd c pd_base
  local -a dsh_paths=()

  # ── DSH 更新缓存 ──
  scan_step "DSH 更新缓存"
  if app_running dsh; then
    skip_note "DSH 更新缓存本次跳过：DeepSeek Harness 正在运行，退出后重跑即可清理"
  else
    d="${HOME}/Library/Caches/@deepseek-aidsh-desktop-updater"
    if [ -e "${d}/update.zip" ]; then dsh_paths+=("${d}/update.zip"); fi
    if [ -e "${d}/pending" ]; then dsh_paths+=("${d}/pending"); fi
    if [ "${#dsh_paths[@]}" -gt 0 ]; then
      add_group "DSH · 更新缓存" "DSH 更新缓存 update.zip + pending/（更新时重新下载）" \
                "$(kb_of_multi "${dsh_paths[@]}")" "${dsh_paths[@]}"
    fi
  fi

  # ── Chrome 临时克隆（需 Chrome 不在运行 + lsof 确认无进程占用）──
  scan_step "Chrome 临时克隆"
  if app_running chrome; then
    skip_note "Chrome 临时克隆本次跳过：Chrome 正在运行，退出后重跑即可清理"
  elif [ -n "${CHROME_CLONE_ROOT}" ] && [ -d "${CHROME_CLONE_ROOT}" ]; then
    if ! command -v lsof >/dev/null 2>&1; then
      skip_note "Chrome 临时克隆本次跳过：找不到 lsof，无法确认目录是否被占用"
    else
      for d in "${CHROME_CLONE_ROOT}"/code_sign_clone.*; do
        [ -d "${d}" ] || continue
        [ -L "${d}" ] && continue
        base=$(basename "${d}")
        [ -d "${d}/Google Chrome.app.bundle/Contents" ] || continue
        refs=$(lsof -nP +D "${d}" 2>/dev/null | head -1)
        if [ -n "${refs}" ]; then
          skip_note "Chrome 临时克隆 ${base} 正被进程使用，已跳过"
          continue
        fi
        add_target "Chrome · 临时克隆" "${d}" \
                   "Chrome 临时克隆 ${base}（退出后生成的临时副本）"
      done
    fi
  fi

  # ── 企业微信 / WXWork 容器缓存 ──
  scan_step "企业微信容器缓存"
  if app_running wxwork; then
    skip_note "企业微信容器缓存本次跳过：企业微信/东北证券客户端正在运行，退出后重跑即可清理"
  else
    for pd in "${HOME}/Library/Containers/com.tencent.WXWorkLocal/Data/Library/Application Support/com.tencent.wecom/Profiles"/*; do
      [ -d "${pd}" ] || continue
      c="${pd}/Cache"
      [ -d "${c}" ] || continue
      [ -L "${c}" ] && continue
      pd_base=$(basename "${pd}")
      add_target "企业微信 · 容器缓存" "${c}" \
                 "企业微信容器 Profiles/${pd_base}/Cache（WXWork 缓存）"
    done
  fi

  # ── 语雀更新安装包残留 ──
  scan_step "语雀安装包残留"
  if app_running yuque; then
    skip_note "语雀安装包残留本次跳过：语雀正在运行，退出后重跑即可清理"
  else
    d="${HOME}/Library/Application Support/yuque-desktop/latest.dmg"
    if [ -f "${d}" ]; then
      _add "语雀 · 安装包残留" "语雀更新安装包 latest.dmg（确认已升级后的残留）" \
           "$(kb_of "${d}")" 0 "${d}"
    fi
  fi

  # ── 华为云会议日志 ──
  scan_step "华为云会议日志"
  if app_running welink; then
    skip_note "华为云会议日志本次跳过：WeLinkMeeting 正在运行，退出后重跑即可清理"
  else
    add_target "应用日志" "${HOME}/Library/Application Support/WeLinkMeeting/Logs" \
               "华为云会议日志 WeLinkMeeting/Logs"
  fi

  # ── 微信运行日志 ──
  scan_step "微信运行日志"
  if app_running wechat; then
    skip_note "微信运行日志本次跳过：微信正在运行，退出后重跑即可清理"
  else
    add_target "应用日志" \
               "${HOME}/Library/Containers/com.tencent.xinWeChat/Data/Documents/app_data/log" \
               "微信运行日志 app_data/log（不触碰聊天记录与附件）"
  fi

  # ── 包管理器缓存 ──
  scan_step "Homebrew 缓存"
  add_target "包管理器缓存" "${HOME}/Library/Caches/Homebrew" \
             "Homebrew 缓存（~/Library/Caches/Homebrew）"

  scan_step "pnpm / npm 缓存"
  add_target "包管理器缓存" "${HOME}/Library/Caches/pnpm" "pnpm 缓存（~/Library/Caches/pnpm）"
  add_target "包管理器缓存" "${HOME}/.npm/_npx" "npm npx 缓存（~/.npm/_npx）"
  add_target "包管理器缓存" "${HOME}/Library/pnpm/store" \
             "pnpm 包存储（下次安装重新下载，不影响已装项目）"

  scan_step "uv 缓存"
  add_target "包管理器缓存" "${HOME}/.cache/uv" \
             "uv 缓存（~/.cache/uv，下次安装重新下载）"
}

# ═════════════════════════════════════════════════════════════════════════════
# 扫描入口
# ═════════════════════════════════════════════════════════════════════════════
WB_LIVE_LOG_KB=0
TM_SKIPPED_LOGS=0
TM_PKG_PENDING=0
TM_NOTE_READY=0

ui_head "缓存清理" \
  "主目录  ${HOME}" \
  "模式  $([ "${SCAN_ONLY}" -eq 1 ] && echo '只扫描，不删除任何文件' || echo '扫描 → 交互式确认清理（移入废纸篓）')" \
  "范围  低风险缓存 / 日志 / 可重建残留（高代价项一律不纳入）" \
  "时间  ${today} $(date '+%H:%M')"
have_filters && ui_note "筛选：只列名字或路径含「$(filters_desc)」的项"

if app_running chrome; then
  ui_warn "Chrome 正在运行：缓存类可清，但临时克隆本次会跳过；建议清后重启浏览器"
fi
if app_running wps; then
  ui_warn "WPS 正在运行：CEF/渲染缓存一般安全，建议清后重启 WPS"
fi
if app_running vscode; then
  ui_warn "VS Code 正在运行：缓存类可清；会话日志/状态类建议清后重启应用"
fi
if app_running cherry; then
  ui_warn "Cherry Studio 正在运行：GPU/渲染缓存清理后窗口可能短暂花屏，建议先退出再清"
fi
if app_running workbuddy; then
  ui_warn "WorkBuddy 正在运行：只清旧日志与已结束会话，活跃日志不碰"
fi
if app_running tencentmeeting; then
  ui_warn "腾讯会议正在运行：日志类目标被进程持有句柄，退出应用后清理更干净（缓存类可随时清）"
fi
ui_note "扫描中…（Chrome / VS Code / Cherry Studio / WPS / WorkBuddy / 腾讯会议 / 通用缓存）"

SCAN_TOTAL=64

scan_chrome
scan_generic
scan_wps
scan_vscode
scan_workbuddy
scan_tencent
scan_cherry

finish_progress

sweep_extra_notes() {
  local n
  for n in ${SKIP_NOTES[@]+"${SKIP_NOTES[@]}"}; do
    ui_note "${n}"
  done
  if [ "${TM_NOTE_READY}" -eq 1 ]; then
    if [ "${TM_SKIPPED_LOGS}" -gt 0 ]; then
      ui_note "腾讯会议 Global/Logs 有 ${TM_SKIPPED_LOGS} 个非时间戳命名的文件（mmap / rp 等活跃句柄），一律不碰"
    fi
    if [ "${TM_PKG_PENDING}" -gt 0 ]; then
      ui_note "另有 ${TM_PKG_PENDING} 个未解压资源包未纳入清理（需重新下载，按高风险项处理）"
    fi
  fi
  if [ "${WB_LIVE_LOG_KB}" -gt 20480 ]; then
    ui_note "WorkBuddy 正在写入的活跃日志另有 $(human "${WB_LIVE_LOG_KB}")（不清理）"
  fi
  ui_note "插件缓存/扩展本体/应用数据/聊天数据库/备份 等高风险或用户数据一律不纳入清理"
}

sweep_finish
