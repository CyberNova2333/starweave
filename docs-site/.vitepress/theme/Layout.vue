<!-- SPDX-License-Identifier: AGPL-3.0-only
     另适用根目录 LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。 -->
<script setup lang="ts">
import DefaultTheme from 'vitepress/theme'
import { computed, onMounted, ref, watch } from 'vue'
import { useData, useRoute, useRouter } from 'vitepress'
import {
  checkAndApplyLanguageRedirect,
  setupLanguageSwitcherListener,
} from './i18n'

const route = useRoute()
const router = useRouter()
const { frontmatter, site, lang } = useData()

const UI_COPY = {
  zh: {
    readingLabel: '简约模式',
    fullLabel: '质感模式',
    readingMobileLabel: '简约模式（已开启）',
    fullMobileLabel: '质感模式（已开启）',
    readingTitle: '简约模式：已开启（极简阅读风格，点击切换质感模式）',
    fullTitle: '简约模式：已关闭（点击开启）',
    switchToFull: '切换到质感模式',
    switchToReading: '切换到简约模式',
    returnedHome: '已回到文档首页，为您恢复质感呈现。',
    autoReading: '检测到您正在读文档，已为您减少界面干扰。',
    undone: '已撤销简约模式，后续阅读文档将默认保持质感呈现。',
    manualReading: '已切换为简约模式，界面已精简为克制阅读风格。',
    manualFull: '已切换为质感模式，全站视觉特效已恢复。',
    undo: '点击撤销',
    dismiss: '关闭提示',
  },
  en: {
    readingLabel: 'Reading mode',
    fullLabel: 'Full effects',
    readingMobileLabel: 'Reading mode (on)',
    fullMobileLabel: 'Full effects (on)',
    readingTitle: 'Reading mode: on. Switch to full effects.',
    fullTitle: 'Reading mode: off. Switch to reading mode.',
    switchToFull: 'Switch to full effects',
    switchToReading: 'Switch to reading mode',
    returnedHome: 'You are back on the home page. Full visual effects have been restored.',
    autoReading: 'Reading mode is on to reduce distractions.',
    undone: 'Automatic reading mode is off. Future documentation pages will keep full effects.',
    manualReading: 'Reading mode is on. The page uses a simpler layout.',
    manualFull: 'Full effects are on. Visual effects have been restored.',
    undo: 'Undo',
    dismiss: 'Dismiss notice',
  },
} as const

type ToastKey = '' | keyof (typeof UI_COPY)['zh']

const uiCopy = computed(() =>
  String(lang.value).toLowerCase().startsWith('en') ? UI_COPY.en : UI_COPY.zh,
)
const hasEnLocale = computed(() => Boolean(site.value?.locales?.en))

const STORAGE_KEY_AUTO_DISABLED = 'cbnv_serious_auto_disabled'
const STORAGE_KEY_MANUAL = 'cbnv_serious_manual'

const isSeriousMode = ref(false)
const showToast = ref(false)
const toastKey = ref<ToastKey>('')
const toastMessage = computed(() =>
  toastKey.value ? uiCopy.value[toastKey.value] : '',
)
const hasUndoAction = ref(false)
let toastTimer: ReturnType<typeof setTimeout> | null = null
let previousPathWasHome = true

const isHome = computed(() => {
  const base = site.value?.base || '/'
  const normBase = base.endsWith('/') ? base : `${base}/`
  const baseNoSlash = normBase.slice(0, -1)
  const p = route.path
  return (
    frontmatter.value?.layout === 'home' ||
    p === '/' ||
    p === '/index.html' ||
    p === normBase ||
    (baseNoSlash !== '' && p === baseNoSlash) ||
    p === `${normBase}index.html` ||
    p === `${normBase}en` ||
    p === `${normBase}en/` ||
    p === `${normBase}en/index.html`
  )
})

function applyMode(serious: boolean) {
  isSeriousMode.value = serious
  if (typeof document !== 'undefined') {
    document.documentElement.classList.toggle('serious-mode', serious)
  }
}

function triggerToast(messageKey: Exclude<ToastKey, ''>, showUndo = false, duration = 6500) {
  toastKey.value = messageKey
  hasUndoAction.value = showUndo
  showToast.value = true
  if (toastTimer) clearTimeout(toastTimer)
  toastTimer = setTimeout(() => {
    showToast.value = false
  }, duration)
}

function evaluateRouteMode(isUserNavigation = false) {
  if (typeof window === 'undefined') return
  try {
    const manual = localStorage.getItem(STORAGE_KEY_MANUAL)
    const autoDisabled = localStorage.getItem(STORAGE_KEY_AUTO_DISABLED) === 'true'

    if (manual === 'on') {
      applyMode(true)
      previousPathWasHome = isHome.value
      return
    }
    if (manual === 'off') {
      applyMode(false)
      previousPathWasHome = isHome.value
      return
    }

    if (isHome.value) {
      const wasSerious = isSeriousMode.value
      applyMode(false)
      if (isUserNavigation && !previousPathWasHome && wasSerious) {
        triggerToast('returnedHome', false, 4500)
      }
      previousPathWasHome = true
    } else {
      previousPathWasHome = false
      if (!autoDisabled) {
        applyMode(true)
        if (isUserNavigation || !sessionStorage.getItem('cbnv_serious_toast_shown')) {
          sessionStorage.setItem('cbnv_serious_toast_shown', 'true')
          triggerToast('autoReading', true, 7000)
        }
      } else {
        applyMode(false)
      }
    }
  } catch {
    applyMode(!isHome.value)
  }
}

function undoSerious() {
  try {
    localStorage.setItem(STORAGE_KEY_AUTO_DISABLED, 'true')
    localStorage.removeItem(STORAGE_KEY_MANUAL)
  } catch {}
  applyMode(false)
  triggerToast('undone', false, 4500)
}

function toggleManual() {
  const next = !isSeriousMode.value
  applyMode(next)
  try {
    localStorage.setItem(STORAGE_KEY_MANUAL, next ? 'on' : 'off')
  } catch {}
  triggerToast(next ? 'manualReading' : 'manualFull', false, 4500)
}

type MotionWindow = Window & { __docsMotion?: boolean }

onMounted(() => {
  previousPathWasHome = isHome.value
  evaluateRouteMode(false)
  if (hasEnLocale.value) {
    const siteBase = site.value?.base || '/'
    setupLanguageSwitcherListener(router, siteBase)
    if (checkAndApplyLanguageRedirect(siteBase)) return
  }

  void import('./toggle')
    .then(({ setupAppearanceToggle }) => setupAppearanceToggle())
    .catch(() => undefined)

  const win = window as MotionWindow
  if (!win.__docsMotion) {
    win.__docsMotion = true
    void Promise.all([import('./vendor/animejs/anime.esm.min.js'), import('./motion')])
      .then(([anime, { setupDocsMotion }]) => setupDocsMotion(router, anime as any))
      .catch(() => {
        win.__docsMotion = false
      })
  }
})

watch(
  () => route.path,
  () => {
    evaluateRouteMode(true)
  },
)
</script>

<template>
  <DefaultTheme.Layout>
    <template #layout-top>
      <Transition name="cbnv-deco-fade">
        <div
          v-if="!isSeriousMode && isHome"
          class="docs-deco"
          aria-hidden="true"
        >
          <i class="docs-deco__band"></i>
          <i class="docs-deco__orb docs-deco__orb--a"></i>
          <i class="docs-deco__orb docs-deco__orb--b"></i>
          <i class="docs-deco__orb docs-deco__orb--c"></i>
        </div>
        <div
          v-else-if="!isSeriousMode"
          class="docs-deco docs-deco--subtle"
          aria-hidden="true"
        >
          <i class="docs-deco__band"></i>
          <i class="docs-deco__orb docs-deco__orb--a"></i>
        </div>
      </Transition>
    </template>

    <template #nav-bar-content-after>
      <button
        type="button"
        class="cbnv-serious-toggle"
        :class="{ 'is-active': isSeriousMode }"
        :title="isSeriousMode ? uiCopy.readingTitle : uiCopy.fullTitle"
        :aria-label="isSeriousMode ? uiCopy.switchToFull : uiCopy.switchToReading"
        @click="toggleManual"
      >
        <span class="cbnv-serious-toggle__icon" aria-hidden="true">
          <svg
            v-if="isSeriousMode"
            viewBox="0 0 16 16"
            width="13"
            height="13"
            fill="none"
            stroke="currentColor"
            stroke-width="1.6"
            stroke-linecap="round"
            stroke-linejoin="round"
          >
            <rect x="2.5" y="2" width="11" height="12" rx="1.5" />
            <path d="M5.5 5.5h5M5.5 8h5M5.5 10.5h3" />
          </svg>
          <svg
            v-else
            viewBox="0 0 16 16"
            width="13"
            height="13"
            fill="none"
            stroke="currentColor"
            stroke-width="1.6"
            stroke-linecap="round"
            stroke-linejoin="round"
          >
            <path
              d="M8 1.5v3M8 11.5v3M1.5 8h3M11.5 8h3M3.4 3.4l2.1 2.1M10.5 10.5l2.1 2.1M3.4 12.6l2.1-2.1M10.5 5.5l2.1-2.1"
            />
          </svg>
        </span>
        <span class="cbnv-serious-toggle__label">{{
          isSeriousMode ? uiCopy.readingLabel : uiCopy.fullLabel
        }}</span>
      </button>
    </template>

    <template #nav-screen-content-after>
      <div class="cbnv-serious-toggle-mobile-wrap">
        <button
          type="button"
          class="cbnv-serious-toggle cbnv-serious-toggle--mobile"
          :class="{ 'is-active': isSeriousMode }"
          :aria-label="isSeriousMode ? uiCopy.switchToFull : uiCopy.switchToReading"
          @click="toggleManual"
        >
          <span class="cbnv-serious-toggle__icon" aria-hidden="true">
            <svg
              v-if="isSeriousMode"
              viewBox="0 0 16 16"
              width="13"
              height="13"
              fill="none"
              stroke="currentColor"
              stroke-width="1.6"
              stroke-linecap="round"
              stroke-linejoin="round"
            >
              <rect x="2.5" y="2" width="11" height="12" rx="1.5" />
              <path d="M5.5 5.5h5M5.5 8h5M5.5 10.5h3" />
            </svg>
            <svg
              v-else
              viewBox="0 0 16 16"
              width="13"
              height="13"
              fill="none"
              stroke="currentColor"
              stroke-width="1.6"
              stroke-linecap="round"
              stroke-linejoin="round"
            >
              <path
                d="M8 1.5v3M8 11.5v3M1.5 8h3M11.5 8h3M3.4 3.4l2.1 2.1M10.5 10.5l2.1 2.1M3.4 12.6l2.1-2.1M10.5 5.5l2.1-2.1"
              />
            </svg>
          </span>
          <span class="cbnv-serious-toggle__label">{{
            isSeriousMode ? uiCopy.readingMobileLabel : uiCopy.fullMobileLabel
          }}</span>
        </button>
      </div>
    </template>

    <template #layout-bottom>
      <Transition name="cbnv-toast-slide">
        <div
          v-if="showToast"
          class="cbnv-serious-toast"
          role="status"
          aria-live="polite"
        >
          <div class="cbnv-serious-toast__body">
            <span class="cbnv-serious-toast__icon" aria-hidden="true">
              <svg
                v-if="!isSeriousMode"
                viewBox="0 0 16 16"
                width="15"
                height="15"
                fill="none"
                stroke="currentColor"
                stroke-width="1.6"
                stroke-linecap="round"
                stroke-linejoin="round"
              >
                <path
                  d="M8 1.5v3M8 11.5v3M1.5 8h3M11.5 8h3M3.4 3.4l2.1 2.1M10.5 10.5l2.1 2.1M3.4 12.6l2.1-2.1M10.5 5.5l2.1-2.1"
                />
              </svg>
              <svg
                v-else
                viewBox="0 0 16 16"
                width="15"
                height="15"
                fill="none"
                stroke="currentColor"
                stroke-width="1.6"
                stroke-linecap="round"
                stroke-linejoin="round"
              >
                <rect x="2.5" y="2" width="11" height="12" rx="1.5" />
                <path d="M5.5 5.5h5M5.5 8h5M5.5 10.5h3" />
              </svg>
            </span>
            <span class="cbnv-serious-toast__message">
              {{ toastMessage }}
              <button
                v-if="hasUndoAction"
                type="button"
                class="cbnv-serious-toast__undo"
                @click="undoSerious"
              >
                {{ uiCopy.undo }}
              </button>
            </span>
          </div>
          <button
            type="button"
            class="cbnv-serious-toast__close"
            :aria-label="uiCopy.dismiss"
            @click="showToast = false"
          >
            <svg
              viewBox="0 0 12 12"
              width="10"
              height="10"
              fill="none"
              stroke="currentColor"
              stroke-width="1.6"
              stroke-linecap="round"
              aria-hidden="true"
            >
              <path d="M2 2l8 8M10 2l-8 8" />
            </svg>
          </button>
        </div>
      </Transition>
    </template>
  </DefaultTheme.Layout>
</template>
