// SPDX-License-Identifier: AGPL-3.0-only
// 本文件为 Starweave · 星织 文档站第一方源码，适用 GNU AGPL-3.0-only 及根目录
// LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
import DefaultTheme from 'vitepress/theme'
import type { Theme } from 'vitepress'
import Layout from './Layout.vue'
import './style.css'

// 语言导流与切换监听统一收敛于 Layout.vue 单一挂载入口，避免与 enhanceApp 重复初始化或二次跳转。
const theme: Theme = {
  extends: DefaultTheme,
  Layout,
}

export default theme
