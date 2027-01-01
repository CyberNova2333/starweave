// SPDX-License-Identifier: AGPL-3.0-only
// 本文件为 Starweave · 星织 文档站第一方源码，适用 GNU AGPL-3.0-only 及根目录
// LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
import { existsSync, readdirSync, statSync } from 'node:fs'
import { dirname, join, posix, relative, resolve, sep } from 'node:path'
import { fileURLToPath } from 'node:url'
import { defineConfig } from 'vitepress'

const CONFIG_DIR = dirname(fileURLToPath(import.meta.url))
const SITE_ROOT = resolve(CONFIG_DIR, '..')
const REPO_ROOT = resolve(SITE_ROOT, '..')
const GUIDE_ROOT = resolve(REPO_ROOT, 'docs/guide')
const REPO_BASE_URL = 'https://github.com/CyberNova2333/starweave'
const GUIDE_REPO_PREFIX = 'docs/guide'

const FULL_REPO_CHECKOUT = existsSync(resolve(REPO_ROOT, 'addons'))
const EXPORT_OMITTED_PREFIXES = ['addons/', 'samples/', 'tools/', 'tests/']
const EXPORT_OMITTED_EXACT = new Set(['AGENTS.md', 'project.godot'])

function collectGuideRelativeMarkdown(dir: string, out: string[] = []): string[] {
  for (const name of readdirSync(dir)) {
    const full = join(dir, name)
    const st = statSync(full)
    if (st.isDirectory()) {
      collectGuideRelativeMarkdown(full, out)
    } else if (name.endsWith('.md')) {
      out.push(relative(GUIDE_ROOT, full).split(sep).join('/'))
    }
  }
  return out
}

function assertBilingualParity(): void {
  const zh = new Set<string>()
  const en = new Set<string>()
  for (const rel of collectGuideRelativeMarkdown(GUIDE_ROOT)) {
    if (rel.startsWith('en/')) en.add(rel.slice(3))
    else zh.add(rel)
  }
  const missing: string[] = []
  for (const rel of zh) {
    if (!en.has(rel)) missing.push(`缺少对应英文页面: docs/guide/en/${rel}`)
  }
  for (const rel of en) {
    if (!zh.has(rel)) missing.push(`存在孤立英文页面: docs/guide/en/${rel}`)
  }
  if (missing.length > 0) {
    throw new Error(`双语页面完整性校验失败（${missing.length} 项）：\n  - ${missing.join('\n  - ')}`)
  }
}

function rewriteEscapingRepoHref(href: string, relativePagePath: string): string | null {
  if (
    !href ||
    href.startsWith('#') ||
    href.startsWith('/') ||
    /^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(href)
  ) {
    return null
  }

  const hashIdx = href.indexOf('#')
  const rawWithoutHash = hashIdx === -1 ? href : href.slice(0, hashIdx)
  const hashPart = hashIdx === -1 ? '' : href.slice(hashIdx)
  const queryIdx = rawWithoutHash.indexOf('?')
  const pathPart = queryIdx === -1 ? rawWithoutHash : rawWithoutHash.slice(0, queryIdx)
  if (!pathPart) return null

  const pageDir = posix.dirname(relativePagePath.replace(/\\/g, '/'))
  const relFromGuide = posix.normalize(posix.join(pageDir === '.' ? '' : pageDir, pathPart))
  if (!relFromGuide.startsWith('../')) return null

  const repoRel = posix.normalize(posix.join(GUIDE_REPO_PREFIX, relFromGuide))
  if (!repoRel || repoRel === '.' || repoRel.startsWith('../') || repoRel.startsWith('/')) {
    return null
  }

  const absTarget = resolve(REPO_ROOT, repoRel)
  if (existsSync(absTarget)) {
    const kind = statSync(absTarget).isDirectory() ? 'tree' : 'blob'
    return `${REPO_BASE_URL}/${kind}/main/${repoRel}${hashPart}`
  }

  // 在完整仓库检出中，不存在的目标不予改写，交由 VitePress ignoreDeadLinks: false 报错阻断。
  // 在中央文档站（cybernova-docs）仅导出文档子集的隔离环境中，addons/、samples/ 等目录未随源导出，仍需稳定改写为 GitHub 外链。
  if (FULL_REPO_CHECKOUT) return null
  const inOmittedTree =
    EXPORT_OMITTED_EXACT.has(repoRel) ||
    EXPORT_OMITTED_PREFIXES.some((prefix) => repoRel.startsWith(prefix))
  if (!inOmittedTree) return null

  const isLikelyDir = pathPart.endsWith('/') || !posix.basename(repoRel).includes('.')
  const kind = isLikelyDir ? 'tree' : 'blob'
  return `${REPO_BASE_URL}/${kind}/main/${repoRel}${hashPart}`
}

const zhSidebar = [
  {
    text: '快速上手',
    collapsed: false,
    items: [
      { text: '文档首页与阅读路径', link: '/' },
      { text: '快速开始与默认入口装配', link: '/getting-started' },
      { text: '中性沙盒试玩导览', link: '/sandbox-tour' },
      { text: '常见问题与首版边界', link: '/faq' },
    ],
  },
  {
    text: '制作游戏',
    collapsed: false,
    items: [
      { text: '第一方原生内容创作', link: '/authoring' },
      { text: '从房间进入战斗再回到原地', link: '/gameplay-flow' },
      { text: '可选默认 UI 与跨平台输入', link: '/default-ui-and-input' },
      { text: '领域状态、剧本与防损存档', link: '/domain-and-saves' },
      { text: '原生服务与可选第三方适配器', link: '/services-and-adapters' },
      { text: '扩展点与公开 API 速查', link: '/extension-reference' },
    ],
  },
  {
    text: '玩家内容包',
    collapsed: false,
    items: [
      { text: '玩家内容包总览', link: '/player-packs' },
      { text: '给玩家：安装、排序与恢复', link: '/packs/install-and-play' },
      { text: '给游戏作者：能力开放与接入', link: '/packs/game-integration' },
      { text: '给创作者：原生工作台与 CLI', link: '/packs/workbench-guide' },
      { text: '端到端演练：双房间与资源包', link: '/packs/walkthrough' },
    ],
  },
]

const enSidebar = [
  {
    text: 'Getting Started',
    collapsed: false,
    items: [
      { text: 'Home & Reading Paths', link: '/en/' },
      { text: 'Quick Start & First Room', link: '/en/getting-started' },
      { text: 'Neutral Sandbox Tour', link: '/en/sandbox-tour' },
      { text: 'FAQ & v1 Boundaries', link: '/en/faq' },
    ],
  },
  {
    text: 'Building Games',
    collapsed: false,
    items: [
      { text: 'First-Party Content Authoring', link: '/en/authoring' },
      { text: 'From Room to Battle and Back', link: '/en/gameplay-flow' },
      { text: 'Default UI & Cross-Platform Input', link: '/en/default-ui-and-input' },
      { text: 'Domain State, Narrative & Saves', link: '/en/domain-and-saves' },
      { text: 'Native Services & Third-Party Adapters', link: '/en/services-and-adapters' },
      { text: 'Extension Points & API Reference', link: '/en/extension-reference' },
    ],
  },
  {
    text: 'Player Content Packs',
    collapsed: false,
    items: [
      { text: 'Player Content Packs Overview', link: '/en/player-packs' },
      { text: 'For Players: Install & Recovery', link: '/en/packs/install-and-play' },
      { text: 'For Game Authors: Integration', link: '/en/packs/game-integration' },
      { text: 'For Creators: Workbench & CLI', link: '/en/packs/workbench-guide' },
      { text: 'End-to-End Walkthrough', link: '/en/packs/walkthrough' },
    ],
  },
]

function githubSlugify(raw: string): string {
  return raw
    .trim()
    .toLowerCase()
    .replace(/[`~!@#$%^&*()+=[\]{}\\|;:'",.<>/?！￥…（）—【】‘；：”“’。，、？「」《》·]/g, '')
    .replace(/\s+/g, '-')
}

export default defineConfig({
  srcDir: '../docs/guide',
  base: '/',
  cleanUrls: true,
  lastUpdated: true,
  ignoreDeadLinks: false,

  buildEnd() {
    assertBilingualParity()
  },

  head: [
    ['link', { rel: 'icon', type: 'image/png', sizes: '32x32', href: '/brand/icon-32.png' }],
    ['link', { rel: 'apple-touch-icon', sizes: '180x180', href: '/brand/icon-180.png' }],
    ['meta', { property: 'og:type', content: 'website' }],
    ['meta', { name: 'twitter:card', content: 'summary' }],
  ],

  transformHead({ head, pageData, title, description, siteConfig }) {
    const base = siteConfig.site.base || '/'
    if (base !== '/') {
      for (const tag of head) {
        const href = tag[1]?.href
        if (tag[0] === 'link' && typeof href === 'string' && href.startsWith('/brand/')) {
          tag[1].href = `${base.endsWith('/') ? base : `${base}/`}${href.slice(1)}`
        }
      }
    }

    const isEn = pageData.relativePath === 'en/index.md' || pageData.relativePath.startsWith('en/')
    const ogSiteName = isEn ? 'Starweave' : 'Starweave · 星织'
    const ogTitle = title || ogSiteName
    const ogDescription =
      description ||
      (isEn
        ? 'Modular RPG framework for Godot 4.8 Standard — user guides, authoring tutorials and public API reference.'
        : '面向 Godot 4.8 Standard 的模块化 RPG 引擎底座使用指南、内容创作教程与公开接口参考。')
    const ogLocale = isEn ? 'en_US' : 'zh_CN'
    const keywords = isEn
      ? 'Starweave,Godot 4.8,RPG framework,GDScript,modular RPG,bullet-pattern combat,content packs'
      : 'Starweave,星织,Godot 4.8,RPG引擎,GDScript,模块化框架,弹幕回合战斗,内容包'

    return [
      ['meta', { name: 'keywords', content: keywords }],
      ['meta', { property: 'og:site_name', content: ogSiteName }],
      ['meta', { property: 'og:locale', content: ogLocale }],
      ['meta', { property: 'og:title', content: ogTitle }],
      ['meta', { property: 'og:description', content: ogDescription }],
    ]
  },

  markdown: {
    anchor: {
      slugify: githubSlugify,
    },
    config(md) {
      md.core.ruler.push('rewrite_repo_links', (state) => {
        const relativePath: string = state.env?.relativePath || 'index.md'
        const visit = (tokens: any[] | null | undefined) => {
          if (!tokens) return
          for (const token of tokens) {
            if (token.type === 'link_open') {
              const rawHref = token.attrGet('href')
              if (rawHref) {
                const rewritten = rewriteEscapingRepoHref(rawHref, relativePath)
                if (rewritten) {
                  token.attrSet('href', rewritten)
                }
              }
            }
            if (token.children) visit(token.children)
          }
        }
        visit(state.tokens)
      })
    },
  },

  vite: {
    publicDir: resolve(SITE_ROOT, 'public'),
    plugins: [
      {
        name: 'resolve-external-srcdir-deps',
        config: {
          order: 'post',
          handler(config) {
            // Vite 从正文根找不到兄弟目录的嵌套依赖。改由主题的实际导入触发预构建。
            const deps = config.optimizeDeps
            if (deps?.include) deps.include = deps.include.filter((id) => !id.startsWith('vitepress > '))
          },
        },
        transformIndexHtml(_, ctx) {
          // 开发服务器先返回空白模板，避免浏览器在客户端挂载前请求不存在的 favicon.ico。
          if (ctx.server) return [{ tag: 'link', attrs: { rel: 'icon', href: '/brand/icon-32.png' } }]
        },
        resolveId(source, importer, options) {
          if (
            importer &&
            (importer.startsWith(`${GUIDE_ROOT}/`) || importer.startsWith(`${GUIDE_ROOT}\\`)) &&
            !source.startsWith('.') &&
            !source.startsWith('/') &&
            !source.startsWith('\0') &&
            !/^[a-zA-Z]:[\\/]/.test(source)
          ) {
            return this.resolve(source, resolve(SITE_ROOT, 'package.json'), {
              ...options,
              skipSelf: true,
            })
          }
          return null
        },
      },
    ],
    server: {
      port: 5176,
      fs: {
        allow: [SITE_ROOT, GUIDE_ROOT],
      },
    },
  },

  locales: {
    root: {
      label: '简体中文',
      lang: 'zh-CN',
      title: 'Starweave · 星织',
      description: '面向 Godot 4.8 Standard 的模块化 RPG 引擎底座使用指南与公开接口文档',
      themeConfig: {
        siteTitle: 'Starweave · 星织',
        langMenuLabel: '切换语言',
        nav: [
          { text: '首页', link: '/' },
          { text: '快速上手', link: '/getting-started' },
          { text: '制作游戏', link: '/authoring' },
          { text: '玩家内容包', link: '/player-packs' },
          { text: 'API 速查', link: '/extension-reference' },
        ],
        sidebar: {
          '/': zhSidebar,
        },
        outline: { level: [2, 3], label: '本页目录' },
        docFooter: { prev: '上一页', next: '下一页' },
        lastUpdatedText: '最后更新',
        returnToTopLabel: '回到顶部',
        sidebarMenuLabel: '菜单',
        darkModeSwitchLabel: '主题',
        lightModeSwitchTitle: '切换到浅色模式',
        darkModeSwitchTitle: '切换到深色模式',
        footer: {
          message: '原创指南正文另可按 CC BY-SA 4.0 发布 · 代码示例、标识及第三方材料沿用原许可',
          copyright: 'CyberNova · Starweave · 星织 · 引擎与主题 AGPL-3.0-only 及附加条款',
        },
      },
    },
    en: {
      label: 'English',
      lang: 'en-US',
      link: '/en/',
      title: 'Starweave',
      description: 'Modular RPG framework for Godot 4.8 Standard — user guides, authoring tutorials and public API reference',
      themeConfig: {
        siteTitle: 'Starweave',
        langMenuLabel: 'Change language',
        nav: [
          { text: 'Home', link: '/en/' },
          { text: 'Quick Start', link: '/en/getting-started' },
          { text: 'Build Games', link: '/en/authoring' },
          { text: 'Player Packs', link: '/en/player-packs' },
          { text: 'API Reference', link: '/en/extension-reference' },
        ],
        sidebar: {
          '/en/': enSidebar,
        },
        outline: { level: [2, 3], label: 'On this page' },
        docFooter: { prev: 'Previous page', next: 'Next page' },
        lastUpdatedText: 'Last updated',
        returnToTopLabel: 'Return to top',
        sidebarMenuLabel: 'Menu',
        darkModeSwitchLabel: 'Appearance',
        lightModeSwitchTitle: 'Switch to light theme',
        darkModeSwitchTitle: 'Switch to dark theme',
        footer: {
          message: 'Original guide prose is also available under CC BY-SA 4.0 · Code examples, marks and third-party materials retain their licenses',
          copyright: 'CyberNova · Starweave · Engine and theme licensed under AGPL-3.0-only with Additional Terms',
        },
      },
    },
  },

  themeConfig: {
    logo: '/brand/logo.png',
    siteTitle: 'Starweave · 星织',
    socialLinks: [
      {
        icon: 'github',
        link: 'https://github.com/CyberNova2333/starweave',
        ariaLabel: 'GitHub',
      },
    ],
    search: {
      provider: 'local',
      options: {
        locales: {
          root: {
            translations: {
              button: { buttonText: '搜索文档', buttonAriaLabel: '搜索文档' },
              modal: {
                noResultsText: '没有找到结果',
                resetButtonTitle: '清除查询',
                footer: {
                  selectText: '选择',
                  navigateText: '切换',
                  closeText: '关闭',
                },
              },
            },
          },
          en: {
            translations: {
              button: { buttonText: 'Search docs', buttonAriaLabel: 'Search docs' },
              modal: {
                noResultsText: 'No results found',
                resetButtonTitle: 'Reset query',
                footer: {
                  selectText: 'Select',
                  navigateText: 'Navigate',
                  closeText: 'Close',
                },
              },
            },
          },
        },
      },
    },
    externalLinkIcon: true,
  },
})
