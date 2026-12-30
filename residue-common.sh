#!/usr/bin/env bash
# residue-common.sh — 已卸载应用残留扫描公共库
#
# 供 orphan-sweep.sh 使用；把「已装 App 指纹 / 白名单 / 聚合判定」集中维护，
# 避免扫描规则散落在业务脚本里。
#
# 调用方约定（需先 source sweep-common.sh，设置 LIB / HOME）：
#   SCAN_SYSTEM=0|1      是否额外扫 /Library（只读展示）
#   MIN_AGE_DAYS=0|N     只看闲置 ≥ N 天的条目
#   residue_collect_installed   # 填充 INS_IDS / INS_NAMES / INS_TOKENS
#   residue_scan                # 填充 G_NAME / G_CONF / G_KB / G_MTIME /
#                               #       G_ITEMS / G_TOKENS / G_UNKNOWN 与 RES_* 计数
# ─────────────────────────────────────────────────────────────────────────────

# ═════════════════════════════════════════════════════════════════════════════
# 通用词元工具（本脚本独有：残留聚合的宽松匹配）
# ═════════════════════════════════════════════════════════════════════════════

norm()  { printf '%s' "$1" | LC_ALL=C tr 'A-Z' 'a-z' | LC_ALL=C tr -dc 'a-z0-9'; }  # 只留 a-z0-9

# 词元：小写、按非字母数字切分、去掉通用词与 <4 字符的词
# 通用词若不剔除，「Docker Desktop」「yuque-desktop」「x.desktop」会被误判成同一软件
#   ⚠️ 必须写成单行：awk -v 不接受带换行的取值
STOPWORDS="desktop helper agent daemon service services server updater update client electron framework crashpad crashreporter preferences settings setting cache caches support storage workflow open install installer uninstall launcher runner macos macintosh"

tokens_of() {
  printf '%s' "$1" \
    | LC_ALL=C tr 'A-Z' 'a-z' \
    | LC_ALL=C tr -c 'a-z0-9' '\n' \
    | awk -v sw="${STOPWORDS}" '
        BEGIN { n = split(sw, arr, " "); for (i = 1; i <= n; i++) if (arr[i] != "") stop[arr[i]] = 1 }
        length($0) >= 4 && !($0 in stop) { print }
      '
}

# 两个词元集合是否有「相等」或「一方是另一方前缀（长度 ≥6）」的关系
# ⚠️ 两条都是踩出来的：
#    · 不用「任意子串」—— 否则 sparkle-project 与 qtproject 会因 project 粘成一组
#    · 前缀门槛取 6 而非 5 —— 否则 tencent.qq.share 的 share 会吞掉 SharedDefaults
tokens_related() {
  local a b
  while IFS= read -r a; do
    [ -n "${a}" ] || continue
    while IFS= read -r b; do
      [ -n "${b}" ] || continue
      [ "${a}" = "${b}" ] && return 0
      if [ "${#a}" -ge 6 ]; then case "${b}" in "${a}"*) return 0 ;; esac; fi
      if [ "${#b}" -ge 6 ]; then case "${a}" in "${b}"*) return 0 ;; esac; fi
    done <<< "$2"
  done <<< "$1"
  return 1
}

# ═════════════════════════════════════════════════════════════════════════════
# 1. 已装 App 指纹
# ═════════════════════════════════════════════════════════════════════════════

declare -a APP_DIRS=()        # 扫描时临时填充（不对外承诺稳定）
declare -a INS_IDS=()          # bundle id（小写，保留点）
declare -a INS_NAMES=()        # App 名（归一化）
declare -a INS_TOKENS=()       # App 名的词元 + bundle id 组织段，用于宽松匹配

residue_collect_installed() {
  INS_IDS=(); INS_NAMES=(); INS_TOKENS=(); APP_DIRS=()
# 测试专用覆盖：SWEEP_APP_DIRS 完全替代默认列表，跳过对上百个系统 App 的
# PlistBuddy 调用（实测单次扫描从 ~3s 降到 ~0.04s）。
# ⚠️ 必须同时设 SWEEP_TEST_MODE=1：只设 SWEEP_APP_DIRS 会让系统 App 指纹消失，
#    已装软件（如 Safari）被误报成残留，生产环境绝不能误触。
if [ -n "${SWEEP_APP_DIRS:-}" ] && [ "${SWEEP_TEST_MODE:-0}" -eq 1 ]; then
  old_ifs="${IFS}"; IFS=':'
  APP_DIRS=()
  for _dir in ${SWEEP_APP_DIRS}; do
    [ -n "${_dir}" ] && APP_DIRS+=("${_dir}")
  done
  IFS="${old_ifs}"
  unset _dir
else
  APP_DIRS=(
    "/Applications"
    "/Applications/Utilities"
    "/System/Applications"
    "/System/Applications/Utilities"
    "/System/Library/CoreServices/Applications"
    "${HOME}/Applications"
    "/Library/Input Methods"
    "${HOME}/Library/Input Methods"
    "/Library/PreferencePanes"
  )
fi

# 额外指纹目录（冒号分隔）：App 装在非常规位置时可用，测试也靠它注入假 App
if [ -n "${EXTRA_APP_DIRS:-}" ]; then
  old_ifs="${IFS}"; IFS=':'
  for extra_dir in ${EXTRA_APP_DIRS}; do
    [ -n "${extra_dir}" ] && APP_DIRS+=("${extra_dir}")
  done
  IFS="${old_ifs}"
fi


  local dir app name id seg tok
  for dir in "${APP_DIRS[@]}"; do
    [ -d "${dir}" ] || continue
    for app in "${dir}"/*.app; do
      [ -d "${app}" ] || continue
      name=$(basename "${app}" .app)

      local nn; nn=$(norm "${name}")
      [ -n "${nn}" ] && INS_NAMES+=("${nn}")

      while IFS= read -r tok; do
        [ -n "${tok}" ] && INS_TOKENS+=("${tok}")
      done <<< "$(tokens_of "${name}")"

      id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' \
             "${app}/Contents/Info.plist" 2>/dev/null || true)
      [ -n "${id}" ] || continue
      INS_IDS+=("$(id_lc "${id}")")

      # 组织段：com.<org>.<app> 取第 2 段；com.tinyspeck.slackmacgap 取倒数第 2 段
      seg=$(printf '%s' "${id}" | awk -F. 'NF>=3{print $2}')
      [ -n "${seg}" ] && [ "${#seg}" -ge 4 ] && INS_TOKENS+=("$(norm "${seg}")")
      seg=$(printf '%s' "${id}" | awk -F. 'NF>=2{print $(NF-1)}')
      [ -n "${seg}" ] && [ "${#seg}" -ge 4 ] && INS_TOKENS+=("$(norm "${seg}")")
    done
  done
}


# 已装 App 的 bundle id 是否覆盖它（自身 / 父级 / 子级）
is_installed_id() {
  local v; v=$(id_lc "$1")
  [ -n "${v}" ] || return 1
  [ "${#INS_IDS[@]}" -gt 0 ] || return 1
  local a
  for a in "${INS_IDS[@]}"; do
    [ "${v}" = "${a}" ] && return 0
    case "${v}" in "${a}".*) return 0 ;; esac   # 残留是已装 id 的子级，如 xxx.helper
    case "${a}" in "${v}".*) return 0 ;; esac   # 残留是已装 id 的父级
  done
  return 1
}

# 目录名是否对应某个已装 App：整体相等，或词元命中（Code ← Visual Studio Code）
is_installed_name() {
  local n; n=$(norm "$1")
  [ -n "${n}" ] || return 1
  local a
  if [ "${#INS_NAMES[@]}" -gt 0 ]; then
    for a in "${INS_NAMES[@]}"; do
      [ "${n}" = "${a}" ] && return 0
    done
  fi
  local toks; toks=$(tokens_of "$1")
  [ -n "${toks}" ] || return 1
  local t
  while IFS= read -r t; do
    [ -n "${t}" ] || continue
    if [ "${#INS_TOKENS[@]}" -gt 0 ]; then
      for a in "${INS_TOKENS[@]}"; do
        [ "${t}" = "${a}" ] && return 0
        # 前缀：WorkBuddyExtension ← WorkBuddy（≥5 字符，避免 code 吞掉 CodeBuddyExtension）
        if [ "${#a}" -ge 5 ]; then case "${t}" in "${a}"*) return 0 ;; esac; fi
      done
    fi
  done <<< "${toks}"
  return 1
}

# bundle id 兜底：整体或末段能对上某个已装 App 名（draw.io ← draw.io.app）
is_installed_id_as_name() {
  local v; v=$(norm "$1")
  [ -n "${v}" ] || return 1
  local a last; last=$(norm "${1##*.}")
  if [ "${#INS_NAMES[@]}" -gt 0 ]; then
    for a in "${INS_NAMES[@]}"; do
      [ "${v}" = "${a}" ] && return 0
      [ -n "${last}" ] && [ "${last}" = "${a}" ] && return 0
    done
  fi
  return 1
}


# ═════════════════════════════════════════════════════════════════════════════
# 2. 白名单 —— 这些名字不是「卸载残留」，不要误报
# ═════════════════════════════════════════════════════════════════════════════

# 2a. 前缀级：Apple 自家命名空间，以及各家常驻更新器（对应 App 还在时需要它）
IGNORE_ID_PREFIXES=(
  "com.apple."
  "com.google."
  "com.microsoft.autoupdate"
  "com.microsoft.office.licensing"
  "com.adobe.arm"
)

# 2b. 名字级：系统与共享目录（归一化后精确匹配）
IGNORE_NAMES=(
  # macOS 自带
  addressbook addressbookmeta callhistorydb callhistorytransactions
  clouddocs knowledge mobilesync syncservices crashreporter diagnosticreports
  differentialprivacy diskimages fileprovider animoji caches
  icdd homeenergyd familycircled locationaccessstored networkserviceproxy
  unknown loginconfig wwlinksetting
  # 纯配置散件 / 系统内置服务（不是卸载残留）
  icloud tvappservicescontainer isworkflowmyapp loginconfigjson
  settingjson wwlinksettingjson sharedfilelist
  # 开发工具 / SDK 的公共数据目录（不属于某个 App）
  iosentry cef ultralytics
)

is_ignored_id() {
  local v; v=$(id_lc "$1")
  local p
  for p in "${IGNORE_ID_PREFIXES[@]}"; do
    case "${v}" in "${p}"*) return 0 ;; esac
  done
  # 任何一段是 apple 的都算系统（覆盖 systemgroup.com.apple.* / groups.com.apple.*）
  case "${v}" in
    *.apple.*|apple.*) return 0 ;;
  esac
  return 1
}

is_ignored_name() {
  local n; n=$(norm "$1")
  [ -n "${n}" ] || return 1
  local a
  [ "${#IGNORE_NAMES[@]}" -gt 0 ] || return 1
  for a in "${IGNORE_NAMES[@]}"; do
    [ "${n}" = "${a}" ] && return 0
  done
  return 1
}

# 标准 bundle id 形状：至少两段，只含字母数字与 - _
is_bundleid_like() {
  printf '%s' "$1" | LC_ALL=C grep -Eq '^[A-Za-z0-9][A-Za-z0-9_-]*(\.[A-Za-z0-9_-]+)+$'
}

# ═════════════════════════════════════════════════════════════════════════════
# 4. 聚合容器（bash 3.2 无关联数组，用平行数组 + 线性查找）
#    每条路径统一存成 "${kb}<TAB>${path}"，多行即为多条
# ═════════════════════════════════════════════════════════════════════════════

declare -a G_NAME=()     # 组显示名
declare -a G_CONF=()     # high / mid
declare -a G_KB=()       # 合计 KB
declare -a G_MTIME=()    # 最近修改 epoch
declare -a G_ITEMS=()    # 换行分隔的 "kb<TAB>path"
declare -a G_TOKENS=()   # 已用词元（换行分隔）
declare -a G_UNKNOWN=()  # 1 = 未识别

add_hit() {  # add_hit <identity> <path> <kb> <mtime> <conf>
  local ident="$1" path="$2" kb="$3" mt="$4" conf="$5"
  local toks; toks=$(tokens_of "${ident}")
  local idx="" i
  for i in "${!G_NAME[@]}"; do
    if [ "${G_UNKNOWN[$i]}" -eq 0 ] && [ -n "${toks}" ] \
       && tokens_related "${toks}" "${G_TOKENS[$i]}"; then
      idx="${i}"; break
    fi
  done

  if [ -z "${idx}" ]; then
    G_NAME+=("${ident}"); G_CONF+=("${conf}"); G_KB+=("${kb}")
    G_MTIME+=("${mt}");   G_ITEMS+=("${kb}	${path}"); G_TOKENS+=("${toks}"); G_UNKNOWN+=(0)
  else
    G_KB[$idx]=$(( ${G_KB[$idx]} + kb ))
    [ "${mt}" -gt "${G_MTIME[$idx]}" ] && G_MTIME[$idx]="${mt}"
    G_ITEMS[$idx]="${G_ITEMS[$idx]}
${kb}	${path}"
    G_TOKENS[$idx]="${G_TOKENS[$idx]}
${toks}"
    # 普通目录名比 bundle id 更适合当组标题
    if [ "${G_CONF[$idx]}" = "mid" ] && [ "${conf}" = "high" ]; then
      case "${ident}" in *.*) : ;; *) G_NAME[$idx]="${ident}" ;; esac
    fi
  fi
}

add_unknown() {  # add_unknown <path> <kb> <mtime>
  G_UNKNOWN+=(1); G_NAME+=("$1"); G_CONF+=("low")
  G_KB+=("$2"); G_MTIME+=("$3"); G_ITEMS+=("$2	$1"); G_TOKENS+=("")
}

residue_scan() {
  SCAN_SYSTEM="${SCAN_SYSTEM:-0}"
  MIN_AGE_DAYS="${MIN_AGE_DAYS:-0}"
  # 每次调用都从干净状态开始（便于测试/复用）
  G_NAME=(); G_CONF=(); G_KB=(); G_MTIME=(); G_ITEMS=(); G_TOKENS=(); G_UNKNOWN=()
  RES_TOTAL_KB=0; RES_N_ITEMS=0; RES_N_UNKNOWN=0; RES_SCANNED=0
  PROG_TOTAL=0; PROG_DONE=0; PROG_NEXT=0; PROG_LABEL=""
  local loc rest mode suffix entry name conf unknown kb mt loc_short spec

  # ═══════════════════════════════════════════════════════════════════════════
  # 3. 扫描位置
  #    格式 "路径|模式|后缀"
  #      模式 id  = 只接受 bundle id 形状的名字（Caches/Containers 之类噪音多，收紧）
  #      模式 any = bundle id 与普通目录名都接受
  #      后缀     = 只收该扩展名的条目，并把扩展名剥掉当标识
  # ═══════════════════════════════════════════════════════════════════════════

local -a locations=(
  "${LIB}/Application Support|any|"
  "${LIB}/Caches|id|"
  "${LIB}/Preferences|id|plist"
  "${LIB}/Logs|any|"
  "${LIB}/Saved Application State|id|savedState"
  "${LIB}/Containers|id|"
  "${LIB}/Group Containers|gid|"
  "${LIB}/WebKit|id|"
  "${LIB}/HTTPStorages|id|binarycookies"
  "${LIB}/Cookies|id|binarycookies"
  "${LIB}/LaunchAgents|id|plist"
  "${LIB}/Application Scripts|any|"
  "${LIB}/Services|any|"
)

if [ "${SCAN_SYSTEM}" -eq 1 ]; then
  locations+=(
    "/Library/Application Support|any|"
    "/Library/Caches|id|"
    "/Library/Preferences|id|plist"
    "/Library/Logs|any|"
    "/Library/LaunchAgents|id|plist"
    "/Library/LaunchDaemons|id|plist"
  )
fi


# 先数一遍条目总数，进度条才有分母（纯 glob 数数很便宜，耗时全在下面的 du）
PROG_TOTAL=0
for spec in "${locations[@]}"; do
  loc="${spec%%|*}"
  [ -d "${loc}" ] || continue
  for entry in "${loc}"/*; do
    [ -e "${entry}" ] && PROG_TOTAL=$((PROG_TOTAL + 1))
  done
done

# ═════════════════════════════════════════════════════════════════════════════
# 5. 扫描
# ═════════════════════════════════════════════════════════════════════════════

for spec in "${locations[@]}"; do
  loc="${spec%%|*}"
  rest="${spec#*|}"
  mode="${rest%%|*}"
  suffix="${rest#*|}"

  [ -d "${loc}" ] || continue
  case "${loc}" in "${HOME}"*) loc_short="~${loc#"${HOME}"}" ;; *) loc_short="${loc}" ;; esac

  for entry in "${loc}"/*; do
    [ -e "${entry}" ] || continue
    progress_tick "${loc_short}"
    name=$(basename "${entry}")

    if [ -n "${suffix}" ]; then
      case "${name}" in
        *".${suffix}") name="${name%".${suffix}"}" ;;
        *) continue ;;
      esac
    fi

    # Group Containers 的形态是 <10 位 team id>.<bundle id>，剥掉 team id 与 "group."
    # ⚠️ 只在这一类位置剥：放在通用位置时，会把 com.google.Keystone.Agent 的前 10 个
    #    字符当 team id 误剥成 Keystone.Agent，导致整个白名单失效
    if [ "${mode}" = "gid" ]; then
      case "${name}" in
        ??????????.*) name="${name#??????????.}" ;;
      esac
      case "${name}" in
        group.*) name="${name#group.}" ;;
      esac
    fi

    [ -n "${name}" ] || continue
    RES_SCANNED=$((RES_SCANNED + 1))

    conf=""; unknown=0
    if is_bundleid_like "${name}"; then
      is_ignored_id "${name}" && continue
      is_ignored_name "${name}" && continue
      is_installed_id "${name}" && continue
      is_installed_id_as_name "${name}" && continue
      conf="high"
    else
      [ "${mode}" = "id" ] && continue
      is_ignored_name "${name}" && continue
      is_installed_name "${name}" && continue
      if printf '%s' "${name}" | LC_ALL=C grep -Eq '^[A-Za-z0-9][A-Za-z0-9 _.-]*$' \
         && [ "${#name}" -ge 3 ]; then
        conf="mid"
      else
        unknown=1
      fi
    fi

    kb=$(kb_of "${entry}")
    [ "${kb}" -gt 0 ] || continue

    mt=$(stat -f '%m' "${entry}" 2>/dev/null || echo "${now}")
    case "${mt}" in ''|*[!0-9]*) mt="${now}" ;; esac

    if [ "${MIN_AGE_DAYS}" -gt 0 ]; then
      [ "$(( (now - mt) / 86400 ))" -lt "${MIN_AGE_DAYS}" ] && continue
    fi

    if [ "${unknown}" -eq 1 ]; then
      add_unknown "${entry}" "${kb}" "${mt}"
      RES_N_UNKNOWN=$((RES_N_UNKNOWN + 1))
    else
      add_hit "${name}" "${entry}" "${kb}" "${mt}" "${conf}"
      RES_N_ITEMS=$((RES_N_ITEMS + 1))
    fi
    RES_TOTAL_KB=$((RES_TOTAL_KB + kb))
  done
done

finish_progress
}
