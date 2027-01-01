// SPDX-License-Identifier: AGPL-3.0-only；另适用根目录 LICENSE-ADDITIONAL_TERMS-zh-CN.md 附加条款。
// 网页预览显示偏好脚本；与 docs-site 共享主题配合，无第三方代码。
(() => {
  const root = document.documentElement
  const storageKey = 'starweave-preview-appearance'
  const scheme = window.matchMedia('(prefers-color-scheme: dark)')
  const readPreference = () => {
    try {
      const value = window.localStorage.getItem(storageKey)
      return value === 'light' || value === 'dark' ? value : null
    } catch (_err) {
      return null
    }
  }
  const writePreference = (value) => {
    try {
      window.localStorage.setItem(storageKey, value)
    } catch (_err) {
      // 禁用本地存储时仍保留当前页面切换结果。
    }
  }
  let preference = readPreference()
  root.classList.add('entry-js')
  root.classList.toggle('dark', preference ? preference === 'dark' : scheme.matches)

  const sync = () => {
    const dark = root.classList.contains('dark')
    for (const button of document.querySelectorAll('[data-appearance]')) {
      button.setAttribute('aria-checked', String(dark))
      button.setAttribute('aria-label', dark ? '切换到浅色模式' : '切换到深色模式')
      button.title = dark ? '切换到浅色模式' : '切换到深色模式'
      const scene = button.querySelector('.scene')
      if (scene) {
        scene.classList.toggle('is-night', dark)
        scene.classList.toggle('is-day', !dark)
      }
    }
  }

  const applyDark = (dark, remember) => {
    root.classList.toggle('dark', dark)
    if (remember) {
      preference = dark ? 'dark' : 'light'
      writePreference(preference)
    }
    sync()
  }

  const bind = () => {
    sync()
    for (const button of document.querySelectorAll('[data-appearance]')) {
      button.addEventListener('click', () => {
        applyDark(!root.classList.contains('dark'), true)
      })
      button.addEventListener('pointerenter', () => {
        const scene = button.querySelector('.scene')
        if (scene) scene.classList.add('is-hovered')
      })
      button.addEventListener('pointerleave', () => {
        const scene = button.querySelector('.scene')
        if (scene) scene.classList.remove('is-hovered')
      })
    }
    if (scheme.addEventListener) {
      scheme.addEventListener('change', (event) => {
        if (!preference) applyDark(event.matches, false)
      })
    }
    document.addEventListener('keydown', (event) => {
      if (event.key === 'Escape') {
        for (const menu of document.querySelectorAll('.entry-menu[open]')) {
          menu.open = false
          const summary = menu.querySelector('summary')
          if (summary) summary.focus()
        }
      }
    })
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', bind, { once: true })
  } else {
    bind()
  }
})()
