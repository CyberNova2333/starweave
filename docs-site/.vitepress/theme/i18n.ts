// SPDX-License-Identifier: AGPL-3.0-only
// 本文件为 Starweave · 星织 文档站第一方源码，适用 GNU AGPL-3.0-only 及根目录
// LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。

export const STORAGE_KEY_USER_LANG = 'cbnv_user_lang'

export interface LanguageRouterLike {
  go: (href?: string) => Promise<void> | void
  onBeforeRouteChange?: (to: string) => Promise<boolean | void> | boolean | void
}

/**
 * 检测访客浏览器首选语言。
 * 首选或支持列表中先命中英文返回 'en'，命中中文返回 'zh'，其余语言默认返回 'zh'。
 */
export function detectBrowserLanguage(): 'en' | 'zh' {
  if (typeof navigator === 'undefined') return 'zh'
  const langs =
    navigator.languages && navigator.languages.length
      ? navigator.languages
      : [navigator.language || '']

  for (const lang of langs) {
    if (!lang || typeof lang !== 'string') continue
    const lower = lang.trim().toLowerCase()
    if (lower.startsWith('en')) return 'en'
    if (lower.startsWith('zh')) return 'zh'
  }
  return 'zh'
}

function normalizeBase(base: string): string {
  const trimmed = base.replace(/^\/+|\/+$/g, '')
  return trimmed ? `/${trimmed}/` : '/'
}

function toRelativePath(pathname: string, base: string): string {
  const cleanPath = (pathname || '/').split(/[?#]/, 1)[0] || '/'
  const normalizedBase = normalizeBase(base)
  if (normalizedBase === '/') return cleanPath
  const baseNoTrailing = normalizedBase.slice(0, -1)
  if (cleanPath === baseNoTrailing) return '/'
  if (cleanPath.startsWith(normalizedBase)) {
    return '/' + cleanPath.slice(normalizedBase.length)
  }
  return cleanPath
}

function stripLocaleCanonical(pathname: string, base: string): string {
  let rel = toRelativePath(pathname, base)
  if (rel === '/en' || rel === '/en/' || rel === '/en/index.html') {
    rel = '/'
  } else if (rel.startsWith('/en/')) {
    rel = rel.slice(3)
  }
  rel = rel.replace(/\/index\.html$/, '/').replace(/\.html$/, '')
  if (rel.length > 1 && rel.endsWith('/')) rel = rel.slice(0, -1)
  return rel || '/'
}

function isNeutralRootEntry(relPath: string): boolean {
  return relPath === '' || relPath === '/' || relPath === '/index.html'
}

/**
 * 判断指定路径（自动剥离部署前缀）是否属于英文语言分区。
 */
export function isEnglishPath(path: string, base: string = '/'): boolean {
  const rel = toRelativePath(path, base)
  return rel === '/en' || rel === '/en/' || rel.startsWith('/en/')
}

/**
 * 计算站点根入口向英文首页导流的目标地址（绝不劫持显式深层路径或英文路径）。
 */
export function getRootEntryRedirectUrl(
  targetLang: 'en' | 'zh',
  currentPath: string,
  base: string = '/',
): string | null {
  if (targetLang !== 'en') return null
  const relPath = toRelativePath(currentPath, base)
  if (!isNeutralRootEntry(relPath)) return null

  const normalizedBase = normalizeBase(base)
  const basePrefix = normalizedBase.slice(0, -1)
  const search = typeof window !== 'undefined' ? window.location.search : ''
  const hash = typeof window !== 'undefined' ? window.location.hash : ''
  return `${basePrefix}/en/${search}${hash}`
}

/**
 * 仅在访问中性站点根入口（/ 或 <base>/）时按用户已存偏好或浏览器首选语言导流至英文首页。
 * 直接访问显式页面（如 /faq、/en/、/en/faq）时始终尊重 URL 意图，绝不强制跳走或覆盖用户偏好。
 */
export function checkAndApplyLanguageRedirect(base: string = '/'): boolean {
  if (typeof window === 'undefined') return false
  try {
    const saved = localStorage.getItem(STORAGE_KEY_USER_LANG)
    const targetLang: 'en' | 'zh' =
      saved === 'en' || saved === 'zh' ? saved : detectBrowserLanguage()

    const currentPath = window.location.pathname
    const redirectUrl = getRootEntryRedirectUrl(targetLang, currentPath, base)
    if (redirectUrl && redirectUrl !== currentPath + window.location.search + window.location.hash) {
      window.location.replace(redirectUrl)
      return true
    }
  } catch {}
  return false
}

let isListenerAttached = false

/**
 * 监听顶栏与移动端语言切换点击，并挂接 VitePress 路由前置钩子：
 * 1. 持久化用户显式选择的语言偏好；
 * 2. 在同一文档的中英文对应页面之间切换时，保留当前查询参数与章节锚点（绝不叠加部署前缀）。
 */
export function setupLanguageSwitcherListener(
  router?: LanguageRouterLike,
  base: string = '/',
): void {
  if (typeof document === 'undefined' || isListenerAttached) return
  isListenerAttached = true

  if (router && typeof router.go === 'function') {
    const prevBefore = router.onBeforeRouteChange
    router.onBeforeRouteChange = async (to: string) => {
      if (prevBefore) {
        const res = await prevBefore(to)
        if (res === false) return false
      }
      if (typeof window === 'undefined') return
      const currentSearch = window.location.search
      const currentHash = window.location.hash
      if (!currentSearch && !currentHash) return
      try {
        const toUrl = new URL(to, window.location.origin)
        if (toUrl.origin !== window.location.origin) return
        const fromPath = window.location.pathname
        const fromIsEn = isEnglishPath(fromPath, base)
        const toIsEn = isEnglishPath(toUrl.pathname, base)
        if (fromIsEn === toIsEn) return
        if (stripLocaleCanonical(fromPath, base) !== stripLocaleCanonical(toUrl.pathname, base)) {
          return
        }
        const nextSearch = toUrl.search || currentSearch
        const nextHash = toUrl.hash || currentHash
        const carriedHref = `${toUrl.pathname}${nextSearch}${nextHash}`
        const currentTargetHref = `${toUrl.pathname}${toUrl.search}${toUrl.hash}`
        if (carriedHref !== currentTargetHref) {
          queueMicrotask(() => {
            void router.go(carriedHref)
          })
          return false
        }
      } catch {}
    }
  }

  document.addEventListener(
    'click',
    (event) => {
      const target = event.target
      if (!target || !(target instanceof Element)) return
      const link = target.closest('a')
      if (!link) return

      const inTranslationMenu = !!link.closest(
        '.VPNavBarTranslations, .VPNavScreenTranslations, .VPNavBarExtra .translations',
      )
      const hreflang = (
        link.getAttribute('hreflang') ||
        link.getAttribute('lang') ||
        ''
      ).toLowerCase()
      if (!inTranslationMenu && !hreflang.startsWith('en') && !hreflang.startsWith('zh')) {
        return
      }

      const rawHref = link.getAttribute('href') || ''
      const targetIsEn =
        hreflang.startsWith('en') || isEnglishPath(rawHref, base)

      try {
        localStorage.setItem(STORAGE_KEY_USER_LANG, targetIsEn ? 'en' : 'zh')
      } catch {}
    },
    true,
  )
}
