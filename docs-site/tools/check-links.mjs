#!/usr/bin/env node
// SPDX-License-Identifier: AGPL-3.0-only
// 本文件为 Starweave · 星织 文档站第一方源码，适用 GNU AGPL-3.0-only 及根目录
// LICENSE-ADDITIONAL_TERMS-zh-CN.md（v1.6.7-r4）附加条款。
/**
 * 站内与跨仓链接校验：
 * 1. 扫描单源正文目录 ../docs/guide 下的全部 Markdown 文件（拒绝符号链接）；
 * 2. 校验相对路径链接、绝对路径路由与显式锚点（<a id="..."> / {#id}）；
 * 3. 校验指向 docs/guide 之外的仓库相对路径指向真实存在的文件或目录；
 * 4. 校验 .vitepress/config.mts 中的所有导航与侧栏链接落到真实页面；
 * 5. 若存在 en/ 目录或传入 --require-bilingual，则校验中英文页面 1:1 对称。
 */
import { existsSync, lstatSync, readFileSync, readdirSync, statSync } from 'node:fs'
import { dirname, join, posix, relative, resolve, sep } from 'node:path'
import { fileURLToPath } from 'node:url'

const SCRIPT_DIR = dirname(fileURLToPath(import.meta.url))
const SITE_ROOT = resolve(SCRIPT_DIR, '..')
const REPO_ROOT = resolve(SITE_ROOT, '..')
const GUIDE_ROOT = resolve(REPO_ROOT, 'docs/guide')
const REQUIRE_BILINGUAL = process.argv.includes('--require-bilingual')

const problems = []

function collectMarkdown(dir, out = []) {
  for (const name of readdirSync(dir)) {
    const full = join(dir, name)
    const lst = lstatSync(full)
    if (lst.isSymbolicLink()) {
      problems.push(`禁止符号链接：${relative(REPO_ROOT, full)}`)
      continue
    }
    if (lst.isDirectory()) {
      collectMarkdown(full, out)
    } else if (name.endsWith('.md')) {
      out.push(full)
    }
  }
  return out
}

function checkNoSymlinks(dir, skipNames = new Set()) {
  for (const name of readdirSync(dir)) {
    if (skipNames.has(name)) continue
    const full = join(dir, name)
    const lst = lstatSync(full)
    if (lst.isSymbolicLink()) {
      problems.push(`禁止符号链接：${relative(REPO_ROOT, full)}`)
      continue
    }
    if (lst.isDirectory()) {
      checkNoSymlinks(full, skipNames)
    }
  }
}

function stripNonLinkRegions(raw) {
  const withoutFm = raw.replace(/^---\r?\n[\s\S]*?\r?\n---\r?\n?/, '')
  const withoutFences = withoutFm.replace(/```[\s\S]*?```/g, '')
  return withoutFences.replace(/`[^`\n]+`/g, '')
}

function githubSlugify(raw) {
  return raw
    .trim()
    .toLowerCase()
    .replace(/[`~!@#$%^&*()+=[\]{}\\|;:'",.<>/?！￥…（）—【】‘；：”“’。，、？「」《》·]/g, '')
    .replace(/\s+/g, '-')
}

function extractAnchors(raw) {
  const anchors = new Set()
  const withoutFences = raw
    .replace(/^---\r?\n[\s\S]*?\r?\n---\r?\n?/, '')
    .replace(/```[\s\S]*?```/g, '')
  const htmlRe = /<a\s+[^>]*id=["']([^"']+)["'][^>]*>/gi
  let m
  while ((m = htmlRe.exec(withoutFences)) !== null) anchors.add(m[1])
  const attrRe = /^#{1,6}\s+.*?\{#([A-Za-z0-9_-]+)\}\s*$/gm
  while ((m = attrRe.exec(withoutFences)) !== null) anchors.add(m[1])
  const headingRe = /^#{1,6}\s+(.+?)\s*$/gm
  const seenCounts = new Map()
  while ((m = headingRe.exec(withoutFences)) !== null) {
    const cleaned = m[1].replace(/\s*\{#[A-Za-z0-9_-]+\}\s*$/, '')
    const base = githubSlugify(cleaned)
    if (!base) continue
    const count = seenCounts.get(base) || 0
    seenCounts.set(base, count + 1)
    anchors.add(count === 0 ? base : `${base}-${count}`)
  }
  return anchors
}

// 首页按钮、导航和正文绝对链接共用同一份页面与锚点清单。
function checkGuideRoute(route, source) {
  if (route.startsWith('//')) return
  const [path, fragment] = route.split('#', 2)
  const clean = path.split('?')[0].replace(/^\/+|\/+$/g, '').replace(/\.(?:md|html)$/, '')
  const candidates = clean ? [`${clean}.md`, join(clean, 'index.md')] : ['index.md']
  const page = candidates.map((c) => join(GUIDE_ROOT, c)).find((file) => anchorsByFile.has(file))
  if (!page) {
    problems.push(`${source}: 站内路由无对应页面 (${route})`)
  } else if (fragment && !anchorsByFile.get(page).has(decodeURIComponent(fragment))) {
    problems.push(`${source}: 目标锚点不存在 (${route})`)
  }
}

if (!existsSync(GUIDE_ROOT) || !statSync(GUIDE_ROOT).isDirectory()) {
  console.error(`缺少单源文档目录：${GUIDE_ROOT}`)
  process.exit(1)
}

checkNoSymlinks(SITE_ROOT, new Set(['node_modules', '.git']))

const files = collectMarkdown(GUIDE_ROOT)
const anchorsByFile = new Map()
for (const file of files) {
  anchorsByFile.set(file, extractAnchors(readFileSync(file, 'utf8')))
}

let checked = 0
const mdLinkRe = /(?<!!)\[[^\]]*\]\(([^)\s]+)\)/g

for (const file of files) {
  const relFromGuide = relative(GUIDE_ROOT, file).split(sep).join('/')
  const relFromRepo = relative(REPO_ROOT, file).split(sep).join('/')
  const raw = readFileSync(file, 'utf8')
  const body = stripNonLinkRegions(raw)
  const frontmatter = raw.match(/^---\r?\n([\s\S]*?)\r?\n---\r?\n/)?.[1] || ''
  for (const [, route] of frontmatter.matchAll(/^\s*link:\s*['"]?(\/[^\s'"]*)/gm)) {
    checked += 1
    checkGuideRoute(route, relFromRepo)
  }

  let match
  while ((match = mdLinkRe.exec(body)) !== null) {
    checked += 1
    const rawHref = match[1]
    if (/^(?:https?:|mailto:|tel:|data:)/i.test(rawHref)) continue
    if (rawHref.startsWith('#')) {
      const anchor = decodeURIComponent(rawHref.slice(1))
      const selfAnchors = anchorsByFile.get(file) || new Set()
      if (anchor && !selfAnchors.has(anchor)) {
        problems.push(`${relFromRepo}: 页内锚点缺失 (${rawHref})`)
      }
      continue
    }

    const hashIdx = rawHref.indexOf('#')
    const pathPart = hashIdx === -1 ? rawHref : rawHref.slice(0, hashIdx)
    const anchor = hashIdx === -1 ? '' : rawHref.slice(hashIdx + 1)

    if (pathPart.startsWith('/')) {
      checkGuideRoute(rawHref, relFromRepo)
      continue
    }

    const pageDir = posix.dirname(relFromGuide)
    const joinedGuide = posix.normalize(posix.join(pageDir === '.' ? '' : pageDir, pathPart))
    if (joinedGuide.startsWith('../')) {
      const repoRel = posix.normalize(posix.join('docs/guide', joinedGuide))
      if (!repoRel || repoRel.startsWith('../') || repoRel.startsWith('/')) {
        problems.push(`${relFromRepo}: 相对链接越出仓库根目录 (${rawHref})`)
        continue
      }
      const absTarget = resolve(REPO_ROOT, repoRel)
      if (!existsSync(absTarget)) {
        problems.push(`${relFromRepo}: 跨文档相对链接目标不存在 (${rawHref} -> ${repoRel})`)
      }
      continue
    }

    let targetFile = resolve(GUIDE_ROOT, joinedGuide)
    if (!existsSync(targetFile) && !joinedGuide.endsWith('.md')) {
      const mdCand = resolve(GUIDE_ROOT, `${joinedGuide}.md`)
      const idxCand = resolve(GUIDE_ROOT, joinedGuide, 'index.md')
      if (existsSync(mdCand)) targetFile = mdCand
      else if (existsSync(idxCand)) targetFile = idxCand
    }
    if (!existsSync(targetFile) || !statSync(targetFile).isFile()) {
      problems.push(`${relFromRepo}: 站内相对路径断链 (${rawHref} -> docs/guide/${joinedGuide})`)
      continue
    }
    if (anchor) {
      const decodedAnchor = decodeURIComponent(anchor)
      const targetAnchors = anchorsByFile.get(targetFile) || new Set()
      if (!targetAnchors.has(decodedAnchor)) {
        problems.push(`${relFromRepo}: 目标锚点 #${decodedAnchor} 不存在 (${rawHref})`)
      }
    }
  }
}

// 校验 config.mts 导航与侧栏路由
const configPath = join(SITE_ROOT, '.vitepress', 'config.mts')
const configText = readFileSync(configPath, 'utf8')
for (const [, route] of configText.matchAll(/\blink:\s*['"](\/[^'"]*)['"]/g)) {
  checked += 1
  checkGuideRoute(route, '.vitepress/config.mts')
}

// 双语 1:1 对称性检查（当 en/ 存在或传入 --require-bilingual 时启用）
const zhRelFiles = new Set()
const enRelFiles = new Set()
for (const file of files) {
  const rel = relative(GUIDE_ROOT, file).split(sep).join('/')
  if (rel.startsWith('en/')) enRelFiles.add(rel.slice(3))
  else zhRelFiles.add(rel)
}

if (REQUIRE_BILINGUAL || enRelFiles.size > 0) {
  for (const rel of zhRelFiles) {
    if (!enRelFiles.has(rel)) {
      problems.push(`缺少对应英文页面：docs/guide/en/${rel}`)
    }
  }
  for (const rel of enRelFiles) {
    if (!zhRelFiles.has(rel)) {
      problems.push(`存在孤立英文页面（无对应中文源）：docs/guide/en/${rel}`)
    }
  }
}

if (problems.length > 0) {
  console.error(`检查 ${checked} 条链接，发现 ${problems.length} 个问题：`)
  for (const p of problems) console.error('  - ' + p)
  process.exit(1)
}

console.log(
  `检查 ${checked} 条链接与路由，全部通过（共 ${files.length} 个 Markdown 文件，中文 ${zhRelFiles.size} 篇，英文 ${enRelFiles.size} 篇）。`,
)
