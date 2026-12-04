import { atom, read, update } from 'claude-code'
import type { EngineInterface as Engine, Register } from 'claude-code'

import type { ChangedFile, EditedFile, PipelineWorktree, SelectedDiff } from '../types'

const PANE = 'worktree-diff'
// Pipeline records and generated files: the tree shows the code a run wrote.
const HIDDEN_PREFIXES = ['.claude/']

const worktrees = atom({ plugin: 'worktree-diff', key: 'worktrees' } as const, [])
const currentBranch = atom({ plugin: 'worktree-diff', key: 'currentBranch' } as const, '')
const selectedWorktree = atom({ plugin: 'worktree-diff', key: 'selectedWorktree' } as const, '')
const collapsed = atom({ plugin: 'worktree-diff', key: 'collapsed' } as const, [])
const diff = atom({ plugin: 'worktree-diff', key: 'diff' } as const, null)
const areTestsShown = atom({ plugin: 'worktree-diff', key: 'areTestsShown' } as const, false)
const edited = atom({ plugin: 'worktree-diff', key: 'edited' } as const, null)

const EDITOR_ROWS = 24

const TEST_FOLDERS = ['test', 'tests', 'integration_test', 'test_driver', '__tests__', 'maestro']

function isTest(path: string) {
  const parts = path.split('/')
  const name = parts.at(-1) ?? ''
  return (
    parts.slice(0, -1).some(part => TEST_FOLDERS.includes(part)) ||
    name.endsWith('_test.dart') ||
    /\.(test|spec)\.[a-z]+$/.test(name)
  )
}

async function git($: Engine, dir: string, args: string[]) {
  return $.process.run(['git', ...args], { cwd: dir })
}

// The branch checked out in dir, or the short sha when HEAD is detached.
async function branchOf($: Engine, dir?: string): Promise<string> {
  const { exitCode, stdout } = await $.process.run(['git', 'rev-parse', '--abbrev-ref', 'HEAD'], dir ? { cwd: dir } : {})
  if (exitCode !== 0) return ''
  const branch = stdout.trim()
  if (branch !== 'HEAD') return branch
  const sha = await $.process.run(['git', 'rev-parse', '--short', 'HEAD'], dir ? { cwd: dir } : {})
  return `détachée @ ${sha.stdout.trim()}`
}

async function readJson($: Engine, path: string): Promise<Record<string, unknown> | null> {
  if (!(await $.fs.exists(path))) return null
  return JSON.parse(await $.fs.read(path)) as Record<string, unknown>
}

// The base a run measures its diff against: pipeline.json → base, fix.json → base_sha.
async function baseOf($: Engine, dir: string, entry: string): Promise<string | null> {
  if (entry.startsWith('feature-')) {
    const pipeline = await readJson($, `${dir}/.claude/features/${entry.slice('feature-'.length)}/pipeline.json`)
    return typeof pipeline?.base === 'string' ? pipeline.base : null
  }
  if (entry.startsWith('fix-')) {
    const fix = await readJson($, `${dir}/.claude/fixes/${entry.slice('fix-'.length)}/fix.json`)
    return typeof fix?.base_sha === 'string' ? fix.base_sha : null
  }
  return null
}

async function mergeBaseOf($: Engine, dir: string, base: string): Promise<string | null> {
  for (const ref of [base, `origin/${base}`]) {
    const { exitCode, stdout } = await git($, dir, ['merge-base', 'HEAD', ref])
    if (exitCode === 0) return stdout.trim()
  }
  return null
}

function isShown(path: string) {
  return !HIDDEN_PREFIXES.some(prefix => path.startsWith(prefix))
}

// Committed and uncommitted changes since the merge-base, untracked files included.
async function changedFiles($: Engine, dir: string, mergeBase: string): Promise<ChangedFile[]> {
  const statuses = await git($, dir, ['diff', '--name-status', '-M', mergeBase])
  const counts = await git($, dir, ['diff', '--numstat', '-M', mergeBase])
  const untracked = await git($, dir, ['ls-files', '--others', '--exclude-standard'])

  const byPath = new Map<string, ChangedFile>()
  for (const line of statuses.stdout.split('\n').filter(Boolean)) {
    const [status, ...paths] = line.split('\t')
    const path = paths.at(-1) ?? ''
    byPath.set(path, { path, status: (status ?? '').charAt(0), added: 0, deleted: 0 })
  }
  for (const line of counts.stdout.split('\n').filter(Boolean)) {
    const [added, deleted, ...rest] = line.split('\t')
    // A rename reads "old => new" or "dir/{old => new}"; the new name is what --name-status keys.
    const raw = rest.join('\t')
    const path = raw.includes('=>') ? raw.replace(/\{[^}]*=> ([^}]*)\}/, '$1').replace(/.* => /, '') : raw
    const file = byPath.get(path)
    if (file) {
      file.added = Number(added) || 0
      file.deleted = Number(deleted) || 0
    }
  }
  for (const path of untracked.stdout.split('\n').filter(Boolean)) {
    if (!byPath.has(path)) byPath.set(path, { path, status: '?', added: 0, deleted: 0 })
  }

  return [...byPath.values()].filter(file => isShown(file.path)).sort((a, b) => (a.path < b.path ? -1 : 1))
}

// A /feature or /fix run is a worktree whose branch is feature/<name> or fix/<name> (ADR 0023: an adopted
// session worktree keeps the app's folder name, so the branch names the run, never the folder).
// Its name reads "feature-<name>" or "fix-<name>", as the run's records are keyed.
async function runWorktrees($: Engine): Promise<{ name: string; dir: string }[]> {
  const { exitCode, stdout } = await $.process.run(['git', 'worktree', 'list', '--porcelain'])
  if (exitCode !== 0) return []
  const runs: { name: string; dir: string }[] = []
  let dir = ''
  for (const line of stdout.split('\n')) {
    if (line.startsWith('worktree ')) dir = line.slice('worktree '.length)
    const branch = line.match(/^branch refs\/heads\/(feature|fix)\/(.+)$/)
    if (branch && dir) runs.push({ name: `${branch[1]}-${branch[2]}`, dir })
  }
  return runs
}

// The top level of the session's checkout, '' outside a repository.
async function ownTopLevel($: Engine): Promise<string> {
  const { exitCode, stdout } = await $.process.run(['git', 'rev-parse', '--show-toplevel'])
  return exitCode === 0 ? stdout.trim() : ''
}

// From inside a run worktree, that worktree alone; from anywhere else (main checkout), every run.
async function scan($: Engine): Promise<PipelineWorktree[]> {
  const runs = await runWorktrees($)
  const top = await ownTopLevel($)
  const own = runs.filter(run => run.dir === top)
  const found: PipelineWorktree[] = []
  for (const { name, dir } of own.length > 0 ? own : runs) {
    const base = await baseOf($, dir, name)
    if (base === null) continue
    const branch = await branchOf($, dir)
    const mergeBase = await mergeBaseOf($, dir, base)
    if (mergeBase === null) {
      found.push({ name, dir, base, mergeBase: '', branch, files: [], error: `base ${base} introuvable` })
      continue
    }
    found.push({ name, dir, base, mergeBase, branch, files: await changedFiles($, dir, mergeBase), error: '' })
  }
  return found
}

async function refresh($: Engine) {
  const found = await scan($)
  const branch = await branchOf($)
  await update($, currentBranch, () => branch)
  await update($, worktrees, () => found)
  const current = await read($, selectedWorktree)
  if (!found.some(worktree => worktree.name === current)) {
    await update($, selectedWorktree, () => found[0]?.name ?? '')
  }
}

async function showDiff($: Engine, worktree: PipelineWorktree, file: ChangedFile) {
  const args =
    file.status === '?'
      ? ['diff', '--no-index', '--', '/dev/null', file.path]
      : ['diff', '-M', worktree.mergeBase, '--', file.path]
  const { stdout } = await git($, worktree.dir, args)
  const selected: SelectedDiff = { worktree: worktree.name, path: file.path, source: stdout || '(aucun diff textuel)' }
  await update($, diff, () => selected)
}

async function startEditing($: Engine, worktree: PipelineWorktree, path: string) {
  const text = await $.fs.read(`${worktree.dir}/${path}`)
  const file: EditedFile = { worktree: worktree.name, path, original: text, draft: text, notice: '' }
  await update($, edited, () => file)
}

// Writes the draft unless the file changed on disk since editing began (an agent
// working in the worktree): then the newer text is loaded and nothing is written.
async function save($: Engine, worktree: PipelineWorktree, file: EditedFile, text: string) {
  const path = `${worktree.dir}/${file.path}`
  const onDisk = await $.fs.read(path)
  if (onDisk !== file.original) {
    const reloaded: EditedFile = {
      ...file,
      original: onDisk,
      draft: onDisk,
      notice: 'Le fichier a changé sur le disque entre-temps : rien n’est écrit, voici sa version actuelle.',
    }
    await update($, edited, () => reloaded)
    return
  }
  await $.fs.write(path, text)
  await update($, edited, () => null)
  await refresh($)
  const fresh = (await read($, worktrees)).find(one => one.name === worktree.name)
  const changed = fresh?.files.find(one => one.path === file.path)
  if (fresh && changed) await showDiff($, fresh, changed)
}

type DirNode = { name: string; path: string; dirs: DirNode[]; files: ChangedFile[]; count: number }

type Row =
  | { kind: 'dir'; guide: string; node: DirNode }
  | { kind: 'file'; guide: string; file: ChangedFile; name: string }

function buildTree(files: ChangedFile[]): DirNode {
  const root: DirNode = { name: '', path: '', dirs: [], files: [], count: 0 }
  for (const file of files) {
    const parts = file.path.split('/')
    let node = root
    for (const part of parts.slice(0, -1)) {
      const path = node.path ? `${node.path}/${part}` : part
      let child = node.dirs.find(dir => dir.path === path)
      if (!child) {
        child = { name: part, path, dirs: [], files: [], count: 0 }
        node.dirs.push(child)
      }
      node = child
    }
    node.files.push(file)
  }
  return compress(root)
}

// A folder holding one folder and no file merges with it, as in VS Code: a/b/c on one row.
function compress(node: DirNode): DirNode {
  node.dirs = node.dirs.map(dir => {
    let merged = dir
    let only = merged.dirs[0]
    while (merged.files.length === 0 && merged.dirs.length === 1 && only) {
      merged = { ...only, name: `${merged.name}/${only.name}` }
      only = merged.dirs[0]
    }
    return compress(merged)
  })
  node.count = node.files.length + node.dirs.reduce((sum, dir) => sum + dir.count, 0)
  return node
}

// Folders before files, each with its guide (├─ └─ │), skipping what a folded folder holds.
function treeRows(node: DirNode, folded: string[], prefix = ''): Row[] {
  const children = [
    ...node.dirs.map(dir => ({ kind: 'dir' as const, dir })),
    ...node.files.map(file => ({ kind: 'file' as const, file })),
  ]
  const rows: Row[] = []
  children.forEach((child, index) => {
    const isLast = index === children.length - 1
    // Non-breaking spaces: the desktop collapses ordinary leading whitespace.
    const guide = `${prefix}${isLast ? '└─ ' : '├─ '}`
    if (child.kind === 'dir') {
      rows.push({ kind: 'dir', guide, node: child.dir })
      if (!folded.includes(child.dir.path)) {
        rows.push(...treeRows(child.dir, folded, `${prefix}${isLast ? '   ' : '│  '}`))
      }
    } else {
      rows.push({ kind: 'file', guide, file: child.file, name: child.file.path.split('/').at(-1) ?? child.file.path })
    }
  })
  return rows
}

function statusColor(status: string) {
  if (status === 'A') return 'success'
  if (status === 'D') return 'error'
  if (status === '?') return 'inactive'
  return 'warning'
}

const REFRESH_MS = 30_000
let isStarted = false

// Opens the pane and starts the timer once per load: on a new session from
// session.start, after a hot reload from the first turn end (session.start
// does not run again then).
async function start($: Engine) {
  if (isStarted) return
  isStarted = true
  await refresh($)
  // A session driven from another surface (Remote Control) may place no pane:
  // say so in the status line instead of failing silently.
  const opened = await $.ui.open({ id: PANE, title: 'Worktrees' })
  $.ui.status(opened.isPlaced ? undefined : `worktree-diff : pane non placé (${opened.reason})`)
  $.clock.every(REFRESH_MS, () => {
    void refresh($)
    void clearStatusOncePlaced($)
  })
}

// The pane waits undrawn below 144 columns or with no surface attached; once a
// surface places it, the status line has nothing left to say.
async function clearStatusOncePlaced($: Engine) {
  const panes = await $.ui.panes()
  if (panes.some(pane => pane.id === PANE && pane.isPlaced)) $.ui.status(undefined)
}

export const register: Register = on => {
  isStarted = false

  on('session.start', async ($, e, next) => {
    await start($)
    return next(e)
  })

  on('turn.complete', async ($, e, next) => {
    await start($)
    await refresh($)
    return next(e)
  })

  on('ui.render', { component: 'Pane', requestId: PANE }, async ($, e) => {
    const elements = $.ui.resolve(e)
    const { Box, Button, Code, Text } = elements
    // The mobile app draws no field: there the pane stays read-only.
    const Input = e.surface !== 'mobile' && 'Input' in elements ? elements.Input : undefined
    const all = await read($, worktrees)
    const sessionBranch = await read($, currentBranch)
    const selectedName = await read($, selectedWorktree)
    const folded = await read($, collapsed)
    const shownDiff = await read($, diff)
    const worktree = all.find(one => one.name === selectedName)
    const isDiffShown = shownDiff !== null && shownDiff.worktree === worktree?.name
    const testsShown = await read($, areTestsShown)
    const editedFile = await read($, edited)
    const isEditing =
      Input !== undefined && editedFile !== null && editedFile.worktree === worktree?.name && editedFile.path === shownDiff?.path
    const testCount = worktree?.files.filter(file => isTest(file.path)).length ?? 0
    const visibleFiles = (worktree?.files ?? []).filter(file => testsShown || !isTest(file.path))

    const sessionLine = (
      <Text>
        <Text dimColor>Session sur </Text>
        <Text bold>{sessionBranch || '(pas de dépôt git)'}</Text>
      </Text>
    )

    if (all.length === 0) {
      return (
        <Box flexDirection="column" gap={1}>
          {sessionLine}
          <Text dimColor>Aucun worktree /feature ou /fix actif.</Text>
        </Box>
      )
    }

    return (
      <Box flexDirection="column" gap={1}>
        {sessionLine}
        <Box flexDirection="row" flexWrap="wrap" gap={1}>
          {all.length > 1 && all.map(one => (
            <Button
              key={`wt-${one.name}`}
              label={`${one.name} (${one.files.length})`}
              variant={one.name === selectedName ? 'primary' : 'secondary'}
              onPress={() => update($, selectedWorktree, () => one.name)}
            />
          ))}
          <Button key="refresh" label="Rafraîchir" plain onPress={() => refresh($)} />
          <Button
            key="tests"
            plain
            label={testsShown ? 'Tests affichés' : `Tests masqués (${testCount})`}
            onPress={() => update($, areTestsShown, shown => !shown)}
          />
        </Box>

        {/* Tree and diff side by side: below a long tree the diff falls out of the pane's rows. */}
        <Box flexDirection="row" gap={2}>
        {worktree && (
          <Box flexDirection="column" width={isDiffShown ? '35%' : '100%'} flexShrink={0}>
            {worktree.branch && (
              <Text>
                <Text dimColor>branche </Text>
                <Text bold>{worktree.branch}</Text>
              </Text>
            )}
            <Text dimColor>
              base {worktree.base} · {worktree.mergeBase.slice(0, 9)}
            </Text>
            {worktree.error && <Text color="red">{worktree.error}</Text>}
            {treeRows(buildTree(visibleFiles), folded).map(row =>
              row.kind === 'dir' ? (
                <Box key={`dir-${worktree.name}-${row.node.path}`} flexDirection="row">
                  <Text mono dimColor>{row.guide}</Text>
                  <Button
                    key={`dirbtn-${worktree.name}-${row.node.path}`}
                    plain
                    label={`${folded.includes(row.node.path) ? '▸' : '▾'} ${row.node.name}/`}
                    onPress={() =>
                      update($, collapsed, list =>
                        list.includes(row.node.path)
                          ? list.filter(one => one !== row.node.path)
                          : [...list, row.node.path],
                      )
                    }
                  />
                  <Text dimColor> {row.node.count}</Text>
                </Box>
              ) : (
                <Box key={`file-${worktree.name}-${row.file.path}`} flexDirection="row">
                  <Text mono dimColor>{row.guide}</Text>
                  <Text mono color={statusColor(row.file.status)}>{row.file.status} </Text>
                  <Button
                    key={`filebtn-${worktree.name}-${row.file.path}`}
                    plain
                    dimColor={!(isDiffShown && shownDiff?.path === row.file.path)}
                    label={`${isDiffShown && shownDiff?.path === row.file.path ? '● ' : ''}${row.name}`}
                    onPress={() => showDiff($, worktree, row.file)}
                  />
                  <Text color="diffAdded"> +{row.file.added}</Text>
                  <Text color="diffRemoved"> −{row.file.deleted}</Text>
                </Box>
              ),
            )}
          </Box>
        )}

        {isDiffShown && shownDiff && (
          <Box flexDirection="column" flexGrow={1} flexShrink={1}>
            <Box flexDirection="row" gap={1}>
              <Text bold wrap="truncate-start">{shownDiff.path}</Text>
              {Input && worktree && !isEditing && worktree.files.find(one => one.path === shownDiff.path)?.status !== 'D' && (
                <Button key="edit" label="Éditer" plain onPress={() => startEditing($, worktree, shownDiff.path)} />
              )}
              {!isEditing && (
                <Button key="close-diff" label="Fermer" plain onPress={() => update($, diff, () => null)} />
              )}
            </Box>
            {isEditing && worktree && editedFile ? (
              <Box flexDirection="column" gap={1}>
                {isTest(editedFile.path) && (
                  <Text color="warning">Fichier de test : après le gel (3b), le modifier le sort du gel.</Text>
                )}
                {editedFile.notice && <Text color="warning">{editedFile.notice}</Text>}
                <Input
                  key={`editor-${editedFile.worktree}-${editedFile.path}`}
                  rows={EDITOR_ROWS}
                  autoFocus
                  value={editedFile.draft}
                  submitLabel="enregistrer"
                  onInput={value => update($, edited, file => (file ? { ...file, draft: value } : file))}
                  onSubmit={value => save($, worktree, editedFile, value)}
                />
                <Box flexDirection="row" gap={1}>
                  <Button
                    key="save"
                    label="Enregistrer"
                    variant="primary"
                    onPress={() => save($, worktree, editedFile, editedFile.draft)}
                  />
                  <Button key="cancel" label="Annuler" plain onPress={() => update($, edited, () => null)} />
                  {editedFile.draft !== editedFile.original && <Text dimColor>modifié, non enregistré</Text>}
                </Box>
              </Box>
            ) : (
              <Code source={shownDiff.source} format="diff" path={shownDiff.path} />
            )}
          </Box>
        )}
        </Box>
      </Box>
    )
  })
}
