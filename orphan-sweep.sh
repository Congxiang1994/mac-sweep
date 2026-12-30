#!/usr/bin/env bash
#
# orphan-sweep.sh — 清理 macOS 用户目录里的孤立文件（以已卸载应用的残留为主）
#
# ─────────────────────────────────────────────────────────────────────────────
# 一个入口：直接跑，扫完在终端里挑要清哪些。默认【只扫描 + 等你确认】，
# 没有你的明确输入，一个文件都不会动；所有「删除」都是移入废纸篓。
#
# 扫描范围（只动用户目录，不碰 /Library 与系统文件）：
#   1) 已卸载应用的残留（复用 residue-common.sh 的已装 App 指纹 + 白名单）
#        ~/Library 下的 Application Support / Caches / Preferences / Logs /
#        Saved Application State / Containers / Group Containers / WebKit /
#        HTTPStorages / Cookies / LaunchAgents / Application Scripts / Services
#        —— 名字是标准 bundle id，或是某个软件的名字，却在已装 App 里找不到
#           对应物，才列为候选；按路径逐条列出，可单独挑选。
#      标注：基本确定 = 标准软件标识；待确认 = 只是普通目录名
#   2) Preferences/ByHost 里的孤立偏好
#        ~/Library/Preferences/ByHost/<bundle-id>.<hash>.plist
#        —— bundle id 不属于任何已装 App、也不在系统/更新器白名单里才列出。
#   3) 失效的登录启动项（LaunchAgents）
#        ~/Library/LaunchAgents/*.plist 中 Program / ProgramArguments[0]
#        指向一个不存在路径的条目（目标为相对路径、含变量、位于 /Volumes
#        等无法判断的情况一律跳过；com.apple.* 永远跳过）。
#        已被第 1 类扫到的启动项不重复列出。
#
# 【不会】列进清理清单：
#   - 已装 App 的数据目录、helper 子 id、组织段相近的目录
#   - Apple 自家命名空间（com.apple.* / *.apple.*）与常驻更新器白名单
#   - 认不出归属的目录（只计数，不列候选，哪怕带 --all 也不会动）
#   - 指向相对路径 / 含变量 / /Volumes 的启动项（无法安全判断目标是否存在）
#   - 任何非 ~/Library 下的路径（系统目录、/Library、应用自身、文档、桌面）
#
# 用法：
#   ./orphan-sweep.sh                          # 扫描 → 列清单 → 交互选择
#   ./orphan-sweep.sh ghost                    # 只列名字/路径含 ghost 的项
#   ./orphan-sweep.sh ghost noise              # 多个关键词 = 并集
#   ./orphan-sweep.sh ghost --and cache        # 交集（同时含两词才算）
#   ./orphan-sweep.sh --only ghost,noise       # 逗号连写，等价于空格分隔
#   ./orphan-sweep.sh --min-age 180            # 只看 180 天以上没被动过的条目
#   ./orphan-sweep.sh --scan                   # 只看报告，不进交互
#
# 交互提示可以输入：
#   yes / all          全部移入废纸篓
#   1 3 5 / 1-4 / 1,3  只处理这些编号
#   pick               逐项确认（y=移入 n=跳过 q=结束）
#   q 或回车           结束，未处理的项原样不动
# 处理完还有剩余项时，会把剩余清单再摆出来继续问，直到你说结束。
#
# 非交互用法（脚本化 / CI，仍然有范围闸）：
#   ./orphan-sweep.sh --clean ghost --yes   # 跳过交互，直接清匹配项
#   ./orphan-sweep.sh --clean --all         # 进交互但清单是全部，仍需手输 yes
#   ⚠️ 裸 --clean（既没关键词也没 --all）拒绝执行，退出码 2。
#   ⚠️ --yes 必须带筛选条件：--clean --all --yes 这种「一句话全清空」被堵死。
#
# 筛选（--only 或位置参数，可重复给）：
#   匹配「类别名 / 条目名 / 完整路径」的子串，忽略大小写。
#   多个关键词默认「并集」；--and 取交集；再给一个关键词就切回并集。
#
# ⚠️ 清理走的是「移入废纸篓」（mv 到 ~/.Trash），不是 rm，随时可以拖回来。
#    注意：废纸篓里的东西仍占磁盘，清空废纸篓后空间才真正释放。
#
# 可调环境变量：
#   HOME            用户主目录（测试时指向隔离目录）
#   EXTRA_APP_DIRS  额外参与「已装 App 指纹」的目录，冒号分隔
#   SWEEP_APP_DIRS  ⚠️ 测试专用：冒号分隔，完全替代默认系统 App 目录列表。
#                   必须同时设 SWEEP_TEST_MODE=1 才生效（防止生产环境误触）。
#   FORCE_PROGRESS  置 1 时即使输出被重定向也画进度条（进度条走 stderr）
#
# ⚠️ 本脚本不产生任何临时文件；底层判定由公共库 residue-common.sh 提供。
# ─────────────────────────────────────────────────────────────────────────────
set -u

MIN_AGE_DAYS=0

# 未识别参数先问这里：--min-age 由本脚本消费
sweep_extra_arg() {
  case "$1" in
    --min-age)
      MIN_AGE_DAYS="${2:-0}"
      if [ "$#" -ge 2 ]; then SWEEP_EXTRA_SHIFT=2; else SWEEP_EXTRA_SHIFT=1; fi
      return 0 ;;
  esac
  return 1
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=sweep-common.sh
source "${SCRIPT_DIR}/sweep-common.sh"
# shellcheck source=residue-common.sh
source "${SCRIPT_DIR}/residue-common.sh"

case "${MIN_AGE_DAYS}" in ''|*[!0-9]*) MIN_AGE_DAYS=0 ;; esac

LIB="${HOME}/Library"
[ -d "${LIB}" ] || {
  ui_error "目录不存在: ${LIB}"
  ui_muted "（找不到用户 Library 目录，HOME 是否设置正确？）"
  exit 1
}

SWEEP_HOME="${LIB}"
SCAN_SYSTEM=0

# 进度条分母/总量不在此处预估：residue_scan 会自己数一遍条目并画到 100%

residue_collect_installed

ui_head "孤立文件清理" \
  "主目录    ${HOME}" \
  "已装指纹  ${#INS_NAMES[@]} 个名字 / ${#INS_IDS[@]} 个 bundle id" \
  "时间      $(date '+%Y-%m-%d %H:%M')" \
  "模式      $([ "${SCAN_ONLY}" -eq 1 ] && echo '只扫描，不删除任何文件' || echo '扫描 → 交互式确认清理（移入废纸篓）')"
have_filters && ui_note "筛选：只列名字或路径含「$(filters_desc)」的项"
[ "${MIN_AGE_DAYS}" -gt 0 ] && ui_note "只看闲置 ≥ ${MIN_AGE_DAYS} 天的条目"
ui_note "扫描中…（卸载残留 / ByHost 偏好 / 失效启动项）"

# 通用时间闸：按条目最后修改时间过滤
old_enough() {  # old_enough <路径>
  local p="$1" mt age
  [ "${MIN_AGE_DAYS}" -gt 0 ] || return 0
  mt=$(stat -f '%m' "${p}" 2>/dev/null || echo "${now}")
  case "${mt}" in ''|*[!0-9]*) mt="${now}" ;; esac
  age=$(( (now - mt) / 86400 ))
  [ "${age}" -ge "${MIN_AGE_DAYS}" ]
}

# 已由第 1 类扫描收录的路径（换行分隔），用于第 3 类去重
SEEN_PATHS=""

seen_path() {  # seen_path <路径>；命中返回 0
  case $'\n'"${SEEN_PATHS}"$'\n' in
    *$'\n'"$1"$'\n'*) return 0 ;;
  esac
  return 1
}

remember_path() {  # remember_path <路径>
  case $'\n'"${SEEN_PATHS}"$'\n' in
    *$'\n'"$1"$'\n'*) return 0 ;;
  esac
  SEEN_PATHS="${SEEN_PATHS}${1}"$'\n'
}

# ───────── 1) 已卸载应用的 ~/Library 残留（公共库判定，逐路径入清单）─────────
residue_scan

gidx=0
while [ "${gidx}" -lt "${#G_NAME[@]}" ]; do
  if [ "${G_UNKNOWN[$gidx]}" -eq 0 ]; then
    case "${G_CONF[$gidx]}" in
      high) tag="基本确定" ;;
      mid)  tag="待确认" ;;
      *)    tag="待确认" ;;
    esac
    group_cat="已卸载应用残留 · ${G_NAME[$gidx]}（${tag}）"
    while IFS=$'\t' read -r _gkb gpath; do
      [ -n "${gpath:-}" ] || continue
      remember_path "${gpath}"
      # 所有候选都必须位于 ~/Library 之下（公共库保证，这里再做一次硬校验）
      case "${gpath}" in
        "${LIB}"/*) ;;
        *) continue ;;
      esac
      add_target "${group_cat}" "${gpath}" "${gpath#"${LIB}"/}"
    done <<< "${G_ITEMS[$gidx]}"
  fi
  gidx=$((gidx + 1))
done

# ───────── 2) Preferences/ByHost 里属于已卸载 App 的孤立偏好 ─────────
byhost_dir="${LIB}/Preferences/ByHost"
if [ -d "${byhost_dir}" ]; then
  for bf in "${byhost_dir}"/*.plist; do
    [ -f "${bf}" ] || continue
    bname=$(basename "${bf}" .plist)
    is_bundleid_like "${bname}" || continue
    # ByHost 文件名通常是 <bundle-id>.<UUID/哈希>。若尾段像哈希，再拿剥掉尾段的
    # 标识做一次匹配，避免把名字型 bundle id（如 draw.io）的已装 App 误报成孤立偏好。
    bhash="${bname##*.}"
    bid="${bname}"
    if [ "${#bhash}" -ge 8 ]; then
      case "${bhash}" in
        *[!0-9A-Fa-f-]*) ;;
        *) bid="${bname%.*}" ;;
      esac
    fi
    is_ignored_id "${bname}" && continue
    is_ignored_id "${bid}" && continue
    is_ignored_name "${bname}" && continue
    is_ignored_name "${bid}" && continue
    is_installed_id "${bname}" && continue
    is_installed_id "${bid}" && continue
    is_installed_id_as_name "${bname}" && continue
    is_installed_id_as_name "${bid}" && continue
    old_enough "${bf}" || continue
    add_target "已卸载应用残留 · ByHost 偏好（基本确定）" "${bf}" \
               "Preferences/ByHost/$(basename "${bf}")"
  done
fi

# ───────── 3) 失效的登录启动项（LaunchAgents）─────────
# 判定：Program 或 ProgramArguments[0] 是绝对路径、且该路径已经不存在。
# 跳过：Apple 自身、相对路径/含变量（无法判断）、/Volumes（外接卷可能没挂载）、
#       已被第 1 类收录的条目（避免重复列出）。
la_dir="${LIB}/LaunchAgents"
if [ -d "${la_dir}" ]; then
  for lf in "${la_dir}"/*.plist; do
    [ -f "${lf}" ] || continue
    old_enough "${lf}" || continue
    label=$(/usr/libexec/PlistBuddy -c 'Print :Label' "${lf}" 2>/dev/null || true)
    case "${label}" in
      com.apple.*|*.apple.*) continue ;;
    esac
    prog=$(/usr/libexec/PlistBuddy -c 'Print :Program' "${lf}" 2>/dev/null || true)
    if [ -z "${prog}" ]; then
      prog=$(/usr/libexec/PlistBuddy -c 'Print :ProgramArguments:0' "${lf}" 2>/dev/null || true)
    fi
    [ -n "${prog}" ] || continue
    case "${prog}" in
      "~/"*) prog="${HOME}/${prog#"~/"}" ;;
      /*) ;;
      *) continue ;;   # 相对路径 / 命令名：无法安全判断
    esac
    case "${prog}" in
      *'$'*) continue ;;                    # 含未展开变量，不猜
      /Volumes/*) continue ;;               # 外接卷未挂载时会造成误报
    esac
    [ -e "${prog}" ] && continue            # 目标还在：正常启动项
    seen_path "${lf}" && continue           # 第 1 类已收录，不重复
    add_target "失效的登录启动项" "${lf}" \
               "LaunchAgents/$(basename "${lf}")（目标不存在：${prog}）"
  done
fi

sweep_extra_notes() {
  ui_note "扫描范围仅 ~/Library；系统级 /Library 不在本脚本范围内"
  ui_note "已装指纹 / 白名单来自 residue-common.sh；归属不明项不进入清理清单"
  if [ "${RES_N_UNKNOWN}" -gt 0 ]; then
    ui_muted "本次另有 ${RES_N_UNKNOWN} 处归属不明，仅计数、不列为候选"
  fi
}

sweep_finish
