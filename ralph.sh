#!/bin/bash
# ============================================================================
# Ralph - 自主 AI 代理循环系统
# ============================================================================
# 
# 【核心思想】
#   Ralph 是一个循环执行器，它会反复启动 AI（amp/opencode）来完成任务清单（prd.json）
#   每次循环都是一个全新的 AI 实例，通过外部文件（prd.json、progress.txt、git）保持记忆
#
# 【用法】
#   ralph init              # 初始化项目，安装 skills
#   ralph run [最大迭代次数]  # 执行任务循环
#   ralph status            # 查看任务状态
#   ralph help              # 显示帮助
#
# 【工作流程】
#   1. ralph init           - 初始化项目
#   2. opencode             - 加载 prd skill 生成任务清单
#   3. ralph run 10         - 自动执行任务
#
# ============================================================================

set -e  # 遇到任何错误立即退出脚本

# ============================================================================
# 关键路径 - SCRIPT_DIR 是 ralph.sh 所在目录（用于定位 skills 等资源）
# ============================================================================
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"  # ralph.sh 所在目录
SKILLS_DIR="$SCRIPT_DIR/skills"                              # skills 目录
OPENCODE_SKILLS_DIR="$HOME/.config/opencode/skills"          # opencode 全局 skills 目录

# ============================================================================
# 函数定义区 - 放在脚本前部，保持主逻辑清晰
# ============================================================================

# 显示帮助信息
show_help() {
  cat << 'HELP_EOF'
Ralph - 自主 AI 代理循环系统

用法:
  ralph init              初始化项目，安装 skills 到 opencode
  ralph run [n]           执行任务循环，n 为最大迭代次数（默认 10）
  ralph status            查看任务状态
  ralph help              显示此帮助信息

工作流程:
  1. cd /your/project     进入项目目录
  2. ralph init           初始化（首次使用）
  3. opencode             进入 opencode，加载 prd skill 生成任务
  4. ralph run 10         自动执行任务

目录结构:
  你的项目/
  ├── .ralph/                 Ralph 工作目录
  │   ├── prompt.md           AI 指令（自动生成）
  │   ├── prd.json            任务清单（由 prd skill 生成）
  │   ├── progress.txt        进度日志
  │   └── archive/            历史归档
  ├── src/
  └── ...

环境变量:
  RALPH_AI_TOOL           AI 工具，可选 opencode(默认) 或 amp
  RALPH_WORK_DIR          工作目录名，默认 .ralph
HELP_EOF
}

# 初始化命令 - 创建 .ralph 目录，安装 skills
cmd_init() {
  echo "🚀 Ralph 初始化"
  echo ""
  
  # 1. 创建 .ralph 目录
  if [ ! -d "$WORK_DIR" ]; then
    echo "📁 创建工作目录: $WORK_DIR"
    mkdir -p "$WORK_DIR"
  else
    echo "✅ 工作目录已存在: $WORK_DIR"
  fi
  
  # 2. 释放 prompt.md
  if [ ! -f "$PROMPT_FILE" ]; then
    echo "📝 创建默认 prompt.md"
    generate_default_prompt > "$PROMPT_FILE"
  else
    echo "✅ prompt.md 已存在"
  fi
  
  # 3. 安装 skills 到 opencode 全局目录
  echo ""
  echo "📦 安装 Skills 到 opencode..."
  
  if [ -d "$SKILLS_DIR" ]; then
    mkdir -p "$OPENCODE_SKILLS_DIR"
    
    # 复制 prd skill
    if [ -d "$SKILLS_DIR/prd" ]; then
      if [ ! -d "$OPENCODE_SKILLS_DIR/prd" ]; then
        cp -r "$SKILLS_DIR/prd" "$OPENCODE_SKILLS_DIR/"
        echo "   ✅ 已安装: prd skill"
      else
        echo "   ✅ 已存在: prd skill"
      fi
    fi
    
    # 复制 ralph skill
    if [ -d "$SKILLS_DIR/ralph" ]; then
      if [ ! -d "$OPENCODE_SKILLS_DIR/ralph" ]; then
        cp -r "$SKILLS_DIR/ralph" "$OPENCODE_SKILLS_DIR/"
        echo "   ✅ 已安装: ralph skill"
      else
        echo "   ✅ 已存在: ralph skill"
      fi
    fi
  else
    echo "   ⚠️  Skills 目录不存在: $SKILLS_DIR"
  fi
  
  # 4. 提示下一步
  echo ""
  echo "═══════════════════════════════════════════════════════"
  echo "✅ 初始化完成！"
  echo ""
  echo "下一步:"
  echo "  1. 运行 opencode 进入交互模式"
  echo "  2. 输入: 加载 prd skill，创建 [你的功能描述] 的 PRD"
  echo "  3. 回答澄清问题，生成任务清单"
  echo "  4. 运行: ralph run 10"
  echo "═══════════════════════════════════════════════════════"
}

# 查看状态命令
cmd_status() {
  echo "📊 Ralph 状态"
  echo ""
  echo "📂 工作目录: $WORK_DIR"
  echo ""
  
  if [ ! -f "$PRD_FILE" ]; then
    echo "⚠️  任务清单不存在: $PRD_FILE"
    echo ""
    echo "请先运行 opencode 加载 prd skill 生成任务清单"
    return 1
  fi
  
  echo "📝 任务清单:"
  echo ""
  
  # 使用 jq 显示任务状态
  if command -v jq &> /dev/null; then
    jq -r '.userStories[] | "  " + (if .passes then "✅" else "⬜" end) + " [" + .id + "] " + .title' "$PRD_FILE"
    echo ""
    
    # 统计
    local total=$(jq '.userStories | length' "$PRD_FILE")
    local done=$(jq '[.userStories[] | select(.passes == true)] | length' "$PRD_FILE")
    echo "进度: $done / $total"
  else
    echo "⚠️  需要安装 jq 来查看详细状态"
    cat "$PRD_FILE"
  fi
}

# 执行任务循环命令
cmd_run() {
  local max_iterations=${1:-10}
  
  # 检查 prd.json 是否存在
  if [ ! -f "$PRD_FILE" ]; then
    echo "❌ 任务清单不存在: $PRD_FILE"
    echo ""
    echo "请先运行:"
    echo "  1. ralph init          # 初始化项目"
    echo "  2. opencode            # 加载 prd skill 生成任务"
    return 1
  fi
  
  # 确保 prompt.md 存在
  if [ ! -f "$PROMPT_FILE" ]; then
    echo "📝 创建默认 prompt.md"
    generate_default_prompt > "$PROMPT_FILE"
  fi
  
  # 执行归档检查
  do_archive_check
  
  # 初始化 progress.txt
  init_progress_file
  
  echo "🚀 启动 Ralph - 最大迭代次数: $max_iterations"
  echo "🤖 AI 工具: $AI_TOOL"
  echo "📂 工作目录: $WORK_DIR"
  
  # 核心循环
  for i in $(seq 1 $max_iterations); do
    echo ""
    echo "═══════════════════════════════════════════════════════"
    echo "  🔄 Ralph 第 $i 轮迭代（共 $max_iterations 轮）"
    echo "═══════════════════════════════════════════════════════"
    
    local OUTPUT
    if [ "$AI_TOOL" = "opencode" ]; then
      OUTPUT=$(cat "$PROMPT_FILE" | opencode run 2>&1 | tee /dev/stderr) || true
    else
      OUTPUT=$(cat "$PROMPT_FILE" | amp --dangerously-allow-all 2>&1 | tee /dev/stderr) || true
    fi
    
    # 检查完成信号
    if echo "$OUTPUT" | grep -q "<promise>COMPLETE</promise>"; then
      echo ""
      echo "🎉 Ralph 已完成所有任务！"
      echo "✅ 在第 $i 轮迭代完成（共设置 $max_iterations 轮）"
      return 0
    fi
    
    echo "✅ 第 $i 轮迭代完成，继续下一轮..."
    sleep 2
  done
  
  echo ""
  echo "⚠️  Ralph 达到最大迭代次数 ($max_iterations) 但未完成所有任务"
  echo "📋 请查看 $PROGRESS_FILE 了解当前进度"
  return 1
}

# 归档检查
do_archive_check() {
  if [ -f "$PRD_FILE" ] && [ -f "$LAST_BRANCH_FILE" ]; then
    local current_branch=$(jq -r '.branchName // empty' "$PRD_FILE" 2>/dev/null || echo "")
    local last_branch=$(cat "$LAST_BRANCH_FILE" 2>/dev/null || echo "")
    
    if [ -n "$current_branch" ] && [ -n "$last_branch" ] && [ "$current_branch" != "$last_branch" ]; then
      local date=$(date +%Y-%m-%d)
      local folder_name=$(echo "$last_branch" | sed 's|^ralph/||')
      local archive_folder="$ARCHIVE_DIR/$date-$folder_name"
      
      echo "📦 归档上一轮运行记录: $last_branch"
      mkdir -p "$archive_folder"
      [ -f "$PRD_FILE" ] && cp "$PRD_FILE" "$archive_folder/"
      [ -f "$PROGRESS_FILE" ] && cp "$PROGRESS_FILE" "$archive_folder/"
      echo "   已归档到: $archive_folder"
      
      echo "# Ralph Progress Log" > "$PROGRESS_FILE"
      echo "Started: $(date)" >> "$PROGRESS_FILE"
      echo "---" >> "$PROGRESS_FILE"
    fi
  fi
  
  # 记录当前分支
  if [ -f "$PRD_FILE" ]; then
    local current_branch=$(jq -r '.branchName // empty' "$PRD_FILE" 2>/dev/null || echo "")
    if [ -n "$current_branch" ]; then
      echo "$current_branch" > "$LAST_BRANCH_FILE"
    fi
  fi
}

# 初始化 progress.txt
init_progress_file() {
  if [ ! -f "$PROGRESS_FILE" ]; then
    echo "# Ralph Progress Log" > "$PROGRESS_FILE"
    echo "Started: $(date)" >> "$PROGRESS_FILE"
    echo "---" >> "$PROGRESS_FILE"
  fi
}

# 生成默认的 prompt.md 内容
generate_default_prompt() {
  cat << 'PROMPT_EOF'
# Ralph Agent Instructions

You are an autonomous coding agent working on a software project.

## Your Task

1. Read the PRD at `.ralph/prd.json` (in the .ralph directory)
2. Read the progress log at `.ralph/progress.txt` (check Codebase Patterns section first)
3. Check you're on the correct branch from PRD `branchName`. If not, check it out or create from main.
4. Pick the **highest priority** user story where `passes: false`
5. Implement that single user story
6. Run quality checks (e.g., typecheck, lint, test - use whatever your project requires)
7. Update AGENTS.md files if you discover reusable patterns (see below)
8. If checks pass, commit ALL changes with message: `feat: [Story ID] - [Story Title]`
9. Update the PRD to set `passes: true` for the completed story
10. Append your progress to `.ralph/progress.txt`

## Progress Report Format

APPEND to .ralph/progress.txt (never replace, always append):
```
## [Date/Time] - [Story ID]
- What was implemented
- Files changed
- **Learnings for future iterations:**
  - Patterns discovered (e.g., "this codebase uses X for Y")
  - Gotchas encountered (e.g., "don't forget to update Z when changing W")
  - Useful context (e.g., "the evaluation panel is in component X")
---
```

The learnings section is critical - it helps future iterations avoid repeating mistakes and understand the codebase better.

## Consolidate Patterns

If you discover a **reusable pattern** that future iterations should know, add it to the `## Codebase Patterns` section at the TOP of .ralph/progress.txt (create it if it doesn't exist). This section should consolidate the most important learnings:

```
## Codebase Patterns
- Example: Use `sql<number>` template for aggregations
- Example: Always use `IF NOT EXISTS` for migrations
- Example: Export types from actions.ts for UI components
```

Only add patterns that are **general and reusable**, not story-specific details.

## Update AGENTS.md Files

Before committing, check if any edited files have learnings worth preserving in nearby AGENTS.md files:

1. **Identify directories with edited files** - Look at which directories you modified
2. **Check for existing AGENTS.md** - Look for AGENTS.md in those directories or parent directories
3. **Add valuable learnings** - If you discovered something future developers/agents should know:
   - API patterns or conventions specific to that module
   - Gotchas or non-obvious requirements
   - Dependencies between files
   - Testing approaches for that area
   - Configuration or environment requirements

**Examples of good AGENTS.md additions:**
- "When modifying X, also update Y to keep them in sync"
- "This module uses pattern Z for all API calls"
- "Tests require the dev server running on PORT 3000"
- "Field names must match the template exactly"

**Do NOT add:**
- Story-specific implementation details
- Temporary debugging notes
- Information already in progress.txt

Only update AGENTS.md if you have **genuinely reusable knowledge** that would help future work in that directory.

## Quality Requirements

- ALL commits must pass your project's quality checks (typecheck, lint, test)
- Do NOT commit broken code
- Keep changes focused and minimal
- Follow existing code patterns

## Browser Testing (Required for Frontend Stories)

For any story that changes UI, you MUST verify it works in the browser:

1. Load the `dev-browser` skill
2. Navigate to the relevant page
3. Verify the UI changes work as expected
4. Take a screenshot if helpful for the progress log

A frontend story is NOT complete until browser verification passes.

## Stop Condition

After completing a user story, check if ALL stories have `passes: true`.

If ALL stories are complete and passing, reply with:
<promise>COMPLETE</promise>

If there are still stories with `passes: false`, end your response normally (another iteration will pick up the next story).

## Important

- Work on ONE story per iteration
- Commit frequently
- Keep CI green
- Read the Codebase Patterns section in .ralph/progress.txt before starting
PROMPT_EOF
}

# ============================================================================
# 配置区 - 定义关键路径和参数
# ============================================================================

# 工作目录配置
RALPH_WORK_DIR="${RALPH_WORK_DIR:-.ralph}" # 工作目录名，默认 .ralph
WORK_DIR="$(pwd)/$RALPH_WORK_DIR"          # 完整路径: 当前目录/.ralph/

# 关键文件路径
PRD_FILE="$WORK_DIR/prd.json"              # 任务清单文件
PROGRESS_FILE="$WORK_DIR/progress.txt"     # 进度日志文件
ARCHIVE_DIR="$WORK_DIR/archive"            # 归档目录
LAST_BRANCH_FILE="$WORK_DIR/.last-branch"  # 上次分支记录
PROMPT_FILE="$WORK_DIR/prompt.md"          # AI 指令文件

# AI 工具配置
AI_TOOL="${RALPH_AI_TOOL:-opencode}"       # 默认使用 opencode

# ============================================================================
# 命令解析 - 支持子命令
# ============================================================================

COMMAND="${1:-help}"

case "$COMMAND" in
  init)
    cmd_init
    ;;
  run)
    shift  # 移除第一个参数 "run"
    cmd_run "$@"
    ;;
  status)
    cmd_status
    ;;
  help|--help|-h)
    show_help
    ;;
  *)
    # 如果第一个参数是数字，当作 run 命令处理（兼容旧版用法）
    if [[ "$COMMAND" =~ ^[0-9]+$ ]]; then
      cmd_run "$COMMAND"
    else
      echo "❌ 未知命令: $COMMAND"
      echo ""
      show_help
      exit 1
    fi
    ;;
esac
