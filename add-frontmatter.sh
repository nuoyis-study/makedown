#!/usr/bin/env bash
# add-frontmatter.sh
# 为没有 YAML frontmatter 的 Markdown 文件添加头部
#
# 用法: ./add-frontmatter.sh <目录1> [目录2] [目录3] ...
#
# 逻辑:
#   1. 已有 frontmatter → 提取 date/categories/title 复制到新格式
#   2. 没有 frontmatter → 根据 git commit 时间生成 date，文件名生成 title，第一层目录名生成 categories

set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

log_info()  { echo -e "${GREEN}[INFO]${NC} $*"; }
log_warn()  { echo -e "${YELLOW}[WARN]${NC} $*"; }
log_error() { echo -e "${RED}[ERROR]${NC} $*"; }

# -------------------------------------------------------
# 从 Markdown 文件提取已有 frontmatter 字段
# 返回: title / date / categories (全局变量)
# -------------------------------------------------------
extract_frontmatter() {
    local file="$1"
    _TITLE=""
    _DATE=""
    _CATEGORIES=""
    _TAGS="[]"

    # 取 --- 之间的内容
    local in_front=0
    local fm_lines=()
    while IFS= read -r line; do
        if [[ "$line" == "---" ]]; then
            ((in_front++)) || true
            if (( in_front >= 2 )); then
                break
            fi
            continue
        fi
        if (( in_front == 1 )); then
            fm_lines+=("$line")
        fi
    done < "$file"

    for line in "${fm_lines[@]}"; do
        # title
        if [[ "$line" =~ ^title:\ *\"?(.+?)\"?\ *$ ]]; then
            _TITLE="${BASH_REMATCH[1]}"
            # 去掉可能残留的引号
            _TITLE="${_TITLE%\"}"
            _TITLE="${_TITLE#\"}"
        fi
        # date
        if [[ "$line" =~ ^date:\ *(.+)$ ]]; then
            _DATE="${BASH_REMATCH[1]}"
            _DATE="${_DATE%"${_DATE##*[![:space:]]}"}" # trim trailing
        fi
        # categories (单行列表形式: categories: [a, b])
        if [[ "$line" =~ ^categories:\ *\[(.+)\] ]]; then
            _CATEGORIES="${BASH_REMATCH[1]}"
            _CATEGORIES="${_CATEGORIES// /}"  # 去空格
        fi
        # categories (多行形式，取第一个 - xxx)
        if [[ "$line" =~ ^-\ (.+)$ ]] && [[ -z "$_CATEGORIES" ]]; then
            _CATEGORIES="${BASH_REMATCH[1]}"
        fi
        # tags
        if [[ "$line" =~ ^tags:\ *(.+)$ ]]; then
            _TAGS="${BASH_REMATCH[1]}"
        fi
    done
}

# -------------------------------------------------------
# 判断文件是否已有 frontmatter
# -------------------------------------------------------
has_frontmatter() {
    local file="$1"
    local first_line
    first_line=$(head -1 "$file" | tr -d '[:space:]')
    [[ "$first_line" == "---" ]]
}

# -------------------------------------------------------
# 从 git 获取文件的最早提交时间 (ISO 格式)
# -------------------------------------------------------
git_commit_date() {
    local file="$1"
    local dir
    dir=$(dirname "$file")

    # 找到最近的 .git 目录
    local git_dir=""
    local check="$dir"
    while [[ "$check" != "/" ]]; do
        if [[ -d "$check/.git" ]]; then
            git_dir="$check"
            break
        fi
        check=$(dirname "$check")
    done

    if [[ -n "$git_dir" ]]; then
        local rel_path
        rel_path=$(realpath --relative-to="$git_dir" "$file")
        # 获取最早的提交时间
        local ts
        ts=$(git -C "$git_dir" log --diff-filter=A --follow --format="%aI" -- "$rel_path" 2>/dev/null | tail -1)
        if [[ -n "$ts" ]]; then
            # 转成 YYYY-MM-DD HH:MM:SS
            echo "${ts:0:10} ${ts:11:8}"
            return
        fi
    fi

    # fallback: 用文件修改时间
    local mtime
    mtime=$(stat -c %y "$file" 2>/dev/null || stat -f %Sm "$file" 2>/dev/null)
    echo "${mtime:0:19}"
}

# -------------------------------------------------------
# 从文件名生成 title（去掉扩展名，把 - 和 _ 变空格）
# 你可以自定义这个函数来改变 title 生成逻辑
# -------------------------------------------------------
filename_to_title() {
    local file="$1"
    local basename
    basename=$(basename "$file")
    # 去掉扩展名，其余原样保留（如 C语言-关键字.md → C语言-关键字）
    basename="${basename%.md}"
    basename="${basename%.markdown}"
    echo "$basename"
}

# -------------------------------------------------------
# 从第一层目录名生成 category
# -------------------------------------------------------
get_category() {
    local file="$1"
    local base_dir="$2"
    local rel_path
    rel_path=$(realpath --relative-to="$base_dir" "$file")
    local first_dir="${rel_path%%/*}"
    # 如果文件直接在 base_dir 下，分类为 default
    if [[ "$first_dir" == "$rel_path" ]]; then
        echo "default"
    else
        echo "$first_dir"
    fi
}

# -------------------------------------------------------
# 写入 frontmatter 到文件（插入到开头）
# -------------------------------------------------------
write_frontmatter() {
    local file="$1"
    local title="$2"
    local date="$3"
    local categories="$4"
    local tags="${5:-[]}"

    # 构建 frontmatter
    local fm="---"
    fm+=$'\n'"title: ${title}"
    fm+=$'\n'"date: ${date}"
    if [[ -n "$categories" ]]; then
        fm+=$'\n'"categories: [${categories}]"
    fi
    fm+=$'\n'"tags: ${tags}"
    fm+=$'\n'"---"$'\n'

    # 如果已有 frontmatter，先去掉
    if has_frontmatter "$file"; then
        # 去掉第一个 --- 和第二个 --- 之间的内容（含两行 ---）
        local tmp
        tmp=$(awk '
            BEGIN { found=0; in_fm=0 }
            /^---[[:space:]]*$/ {
                if (found == 0) { found=1; in_fm=1; next }
                else if (in_fm == 1) { in_fm=0; next }
            }
            in_fm == 0 { print }
        ' "$file")
        echo "$fm$tmp" > "$file"
    else
        # 直接在前面插入
        local content
        content=$(cat "$file")
        echo "$fm$content" > "$file"
    fi
}

# -------------------------------------------------------
# 主逻辑
# -------------------------------------------------------
main() {
    if [[ $# -eq 0 ]]; then
        echo "用法: $0 <目录1> [目录2] ..."
        echo ""
        echo "为没有 YAML frontmatter 的 Markdown 文件添加头部。"
        echo "已有 frontmatter 的文件会提取字段重新格式化。"
        exit 1
    fi

    local processed=0
    local skipped=0
    local errors=0

    for base_dir in "$@"; do
        if [[ ! -d "$base_dir" ]]; then
            log_error "目录不存在: $base_dir"
            ((errors++)) || true
            continue
        fi

        log_info "扫描目录: $base_dir"

        # 遍历所有 .md / .markdown 文件（只第一层及子目录，跳过第二层以下由 find 控制）
        while IFS= read -r -d '' file; do
            # 跳过隐藏文件和 node_modules 等
            [[ "$file" == */.* ]] && continue
            [[ "$file" == */node_modules/* ]] && continue

            log_info "处理: $file"

            if has_frontmatter "$file"; then
                # 已有 frontmatter → 提取字段
                extract_frontmatter "$file"
                local title="$_TITLE"
                local date="$_DATE"
                local categories="$_CATEGORIES"
                local tags="$_TAGS"

                # 如果提取不到 date，用 git 时间
                if [[ -z "$date" ]]; then
                    date=$(git_commit_date "$file")
                    log_warn "  frontmatter 中无 date，使用 git commit 时间: $date"
                fi

                # 如果提取不到 title，用文件名
                if [[ -z "$title" ]]; then
                    title=$(filename_to_title "$file")
                    log_warn "  frontmatter 中无 title，使用文件名: $title"
                fi

                # 如果提取不到 categories，用目录名
                if [[ -z "$categories" ]]; then
                    categories=$(get_category "$file" "$base_dir")
                    log_warn "  frontmatter 中无 categories，使用目录名: $categories"
                fi

                # 重新写入格式化后的 frontmatter
                write_frontmatter "$file" "$title" "$date" "$categories" "$tags"
                log_info "  ✓ 已更新 frontmatter (title=$title, date=$date, cat=$categories)"

            else
                # 没有 frontmatter → 生成
                local title
                title=$(filename_to_title "$file")

                local date
                date=$(git_commit_date "$file")

                local categories
                categories=$(get_category "$file" "$base_dir")

                write_frontmatter "$file" "$title" "$date" "$categories" "[]"
                log_info "  ✓ 已添加 frontmatter (title=$title, date=$date, cat=$categories)"
            fi

            ((processed++)) || true

        done < <(find "$base_dir" -mindepth 1 -type f \( -name "*.md" -o -name "*.markdown" \) -print0)
        #                            不限深度，所有 md 都处理
    done

    echo ""
    log_info "完成！处理: $processed | 跳过: $skipped | 错误: $errors"
}

main "$@"