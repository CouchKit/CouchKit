import type { MarkdownRenderer } from 'vitepress'

type Token = ReturnType<MarkdownRenderer['parse']>[number]

const RAW_TASK_PREFIX = /^\[([ xX])\][ \t\r\n]/
const TEXT_TASK_PREFIX = /^\[([ xX])\][ \t]+/
const BARE_TASK_MARKER = /^\[([ xX])\]$/

function addClass(token: Token, className: string): void {
  const existing = token.attrGet('class')
  if (existing && existing.split(/\s+/).includes(className)) return
  token.attrJoin('class', className)
}

function findParentListToken(tokens: Token[], listItemIndex: number): Token | null {
  const targetLevel = tokens[listItemIndex].level - 1
  for (let i = listItemIndex - 1; i >= 0; i--) {
    const token = tokens[i]
    if (
      token.level === targetLevel &&
      (token.type === 'bullet_list_open' || token.type === 'ordered_list_open')
    ) {
      return token
    }
  }
  return null
}

/**
 * Minimal GFM task-list plugin for VitePress's markdown-it instance.
 * Converts `- [ ] ...` / `- [x] ...` list items into disabled checkboxes
 * while keeping zero extra npm dependencies.
 */
export function taskListsPlugin(md: MarkdownRenderer): void {
  md.renderer.rules.task_list_checkbox = (tokens, idx) => {
    const isChecked = tokens[idx].attrGet('checked') !== null
    return `<input class="task-list-item-checkbox" type="checkbox" disabled${isChecked ? ' checked' : ''}>`
  }

  md.core.ruler.after('inline', 'couchkit-task-lists', (state) => {
    const { tokens } = state

    for (let i = 2; i < tokens.length; i++) {
      if (
        tokens[i].type !== 'inline' ||
        tokens[i - 1].type !== 'paragraph_open' ||
        tokens[i - 2].type !== 'list_item_open'
      ) {
        continue
      }

      if (!RAW_TASK_PREFIX.test(tokens[i].content)) continue

      const children = tokens[i].children
      if (!children || children.length === 0 || children[0].type !== 'text') continue

      let checked: boolean | null = null
      const inlineMatch = TEXT_TASK_PREFIX.exec(children[0].content)
      if (inlineMatch) {
        checked = inlineMatch[1].toLowerCase() === 'x'
        children[0].content = children[0].content.slice(inlineMatch[0].length)
        if (children[0].content.length === 0) {
          children.shift()
        }
      } else if (
        children.length > 1 &&
        children[1].type === 'softbreak' &&
        BARE_TASK_MARKER.test(children[0].content)
      ) {
        checked = children[0].content[1].toLowerCase() === 'x'
        children.splice(0, 2)
      }

      if (checked === null) continue

      const checkbox = new state.Token('task_list_checkbox', 'input', 0)
      checkbox.attrSet('class', 'task-list-item-checkbox')
      checkbox.attrSet('type', 'checkbox')
      checkbox.attrSet('disabled', '')
      if (checked) {
        checkbox.attrSet('checked', '')
      }
      children.unshift(checkbox)

      addClass(tokens[i - 2], 'task-list-item')
      const parentList = findParentListToken(tokens, i - 2)
      if (parentList) {
        addClass(parentList, 'contains-task-list')
      }
    }
  })
}
