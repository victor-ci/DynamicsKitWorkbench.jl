// Fails the build on a className with no CSS rule, which renders silently
// unstyled. No maintained linter cross-checks global CSS against JSX literals.
import { readFileSync, readdirSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { join, relative } from 'node:path'

const SRC = fileURLToPath(new URL('../src/', import.meta.url))
const CSS_IDENTIFIER = /^-?[A-Za-z_][A-Za-z0-9_-]*$/

function sourceFiles(dir, out = []) {
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    const full = join(dir, entry.name)
    if (entry.isDirectory()) {
      if (entry.name !== '__tests__') sourceFiles(full, out)
    } else if (/\.(tsx|css)$/.test(entry.name)) {
      out.push(full)
    }
  }
  return out
}

const files = sourceFiles(SRC)
const styles = files.filter((f) => f.endsWith('.css'))
const components = files.filter((f) => f.endsWith('.tsx'))

if (!styles.length || components.length < 20) {
  console.error(
    `check-class-names: expected to scan stylesheets and components, found ${styles.length} css / ${components.length} tsx`,
  )
  process.exit(2)
}

const defined = new Set()
for (const file of styles) {
  for (const match of readFileSync(file, 'utf8').matchAll(/\.(-?[A-Za-z_][A-Za-z0-9_-]*)/g)) {
    defined.add(match[1])
  }
}

const used = new Map()
const unparsed = []
for (const file of components) {
  const source = readFileSync(file, 'utf8')
  const attributes = [...source.matchAll(/className=(?:"([^"]*)"|\{((?:[^{}]|\{[^{}]*\})*)\})/g)]
  // The regex reads one level of brace nesting; refuse to pass on anything deeper.
  const declared = (source.match(/className=/g) ?? []).length
  if (attributes.length !== declared) {
    unparsed.push(`${relative(SRC, file)} (${declared - attributes.length} of ${declared})`)
  }
  for (const match of attributes) {
    const expression = (match[1] != null ? JSON.stringify(match[1]) : match[2])
      // `mode === 'upload' ? …` compares a value; it does not name a class.
      .replace(/[=!]==?\s*['"`][^'"`]*['"`]/g, '')
      .replace(/\$\{[^}]*\}/g, ' ')
    for (const literal of expression.matchAll(/['"`]([^'"`]*)['"`]/g)) {
      for (const token of literal[1].split(/\s+/).filter(Boolean)) {
        if (!CSS_IDENTIFIER.test(token)) continue
        const owners = used.get(token) ?? new Set()
        owners.add(relative(SRC, file))
        used.set(token, owners)
      }
    }
  }
}

if (unparsed.length) {
  console.error('check-class-names: could not read every className attribute:')
  for (const entry of unparsed) console.error(`  ${entry}`)
  console.error('  Extract the class into a variable, or extend the parser.')
  process.exit(2)
}

const orphans = [...used].filter(([token]) => !defined.has(token))
if (orphans.length) {
  console.error(`check-class-names: ${orphans.length} class name(s) have no CSS rule:`)
  for (const [token, owners] of orphans) {
    console.error(`  ${token} — used in ${[...owners].join(', ')}`)
  }
  process.exit(1)
}

console.log(
  `check-class-names: ${used.size} class names across ${components.length} components all have rules`,
)
