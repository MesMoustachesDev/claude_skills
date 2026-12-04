import { expect, test } from 'claude-code/testing'

const PANE = {
  plugin: 'worktree-diff',
  component: 'Pane',
  requestId: 'worktree-diff',
  props: {
    title: 'Worktrees',
    isFocused: false,
    bodyColumns: 100,
    placement: 'dock',
    scroll: { offset: 0, bodyRows: 30 },
    view: {},
  },
} as const

const WORKTREES = '/repo/.claude/worktrees'
// A session worktree adopted by a /feature (ADR 0023): free folder name, run branch.
const ADOPTED = `${WORKTREES}/brave-curie-1a2b3c`

// git worktree list --porcelain: the main checkout, two run folders, an adopted session worktree,
// and a plain session worktree that is no run.
const PORCELAIN = [
  'worktree /repo\nHEAD 111\nbranch refs/heads/develop',
  `worktree ${WORKTREES}/feature-library_feature\nHEAD 222\nbranch refs/heads/feature/library_feature`,
  `worktree ${WORKTREES}/feature-layer_feature\nHEAD 333\nbranch refs/heads/feature/layer_feature`,
  `worktree ${ADOPTED}\nHEAD 444\nbranch refs/heads/fix/adopted_fix`,
  `worktree ${WORKTREES}/quiet-noether-9f8e7d\nHEAD 555\nbranch refs/heads/claude/quiet-noether-9f8e7d`,
].join('\n\n')

type On = Parameters<Parameters<typeof test>[1]>[1]

// files: the worktree's files by path relative to it, each read in turn (the last one stays).
const engine = (on: On, toplevel: string, files: Record<string, string[]> = {}) => {
  on('ui.open', () => ({ value: { isPlaced: true } }))
  on('ui.status', () => ({ value: undefined }))
  on('clock.every', () => ({ value: undefined }))
  on('ui.panes', () => ({ value: [] }))
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('fs.exists', () => ({ value: true }))
  on('fs.read', (_, e) => {
    const relative = Object.keys(files).find(path => e.path.endsWith(`/${path}`))
    if (!relative) return { value: JSON.stringify(e.path.endsWith('/fix.json') ? { base_sha: 'f1x' } : { base: 'develop' }) }
    const versions = files[relative] ?? []
    return { value: (versions.length > 1 ? versions.shift() : versions[0]) ?? '' }
  })
  on('process.run', (_, e) => {
    const argv = e.argv.join(' ')
    const stdout = argv.includes('worktree list --porcelain')
      ? PORCELAIN
      : argv.includes('--show-toplevel')
        ? toplevel
        : argv.includes('--abbrev-ref')
          ? 'feature/x'
          : argv.includes('merge-base')
            ? 'abc'
            : argv.includes('--name-status')
              ? Object.keys(files).map(path => `M\t${path}`).join('\n')
              : ''

    return { value: { exitCode: 0, stdout, stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }
  })
}

test('depuis un worktree de pipeline, le panneau ne montre que lui', async ($, on) => {
  engine(on, `${WORKTREES}/feature-layer_feature`)
  await $.session.start({ cwd: '/', surface: 'desktop', isInteractive: true })

  const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })

  expect(await ui.find({ type: 'Button', key: 'wt-feature-library_feature' })).toBeUndefined()
  expect(await ui.find({ type: 'Button', key: 'wt-feature-layer_feature' })).toBeUndefined()
  expect((await ui.find({ type: 'Text', text: /base develop/ }))?.text).toContain('base develop')
  await ui.unmount()
})

test('depuis le checkout principal, le panneau montre tous les worktrees', async ($, on) => {
  engine(on, '/repo')
  await $.session.start({ cwd: '/', surface: 'desktop', isInteractive: true })

  const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })

  expect(await ui.find({ type: 'Button', key: 'wt-feature-library_feature' })).toBeDefined()
  expect(await ui.find({ type: 'Button', key: 'wt-feature-layer_feature' })).toBeDefined()
  expect(await ui.find({ type: 'Button', key: 'wt-fix-adopted_fix' })).toBeDefined()
  expect(await ui.find({ type: 'Button', key: 'wt-claude-quiet-noether-9f8e7d' })).toBeUndefined()
  await ui.unmount()
})

test('un worktree de session adopté par un run se reconnaît à sa branche', async ($, on) => {
  engine(on, ADOPTED)
  await $.session.start({ cwd: '/', surface: 'desktop', isInteractive: true })

  const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })

  expect(await ui.find({ type: 'Button', key: 'wt-feature-layer_feature' })).toBeUndefined()
  expect((await ui.find({ type: 'Text', text: /base f1x/ }))?.text).toContain('base f1x')
  await ui.unmount()
})

const FILE = 'lib/a.dart'
const LAYER = `${WORKTREES}/feature-layer_feature`

async function openDiff($: Parameters<Parameters<typeof test>[1]>[0], surface: 'desktop' | 'mobile') {
  await $.session.start({ cwd: '/', surface, isInteractive: true })
  const ui = await $.ui.mount({ ...PANE, surface })
  await ui.press({ key: `filebtn-feature-layer_feature-${FILE}` })
  return ui
}

test('le fichier choisi s’édite et s’enregistre dans son worktree', async ($, on) => {
  engine(on, LAYER, { [FILE]: ['avant\n'] })
  const writes: { path: string; text: string }[] = []
  on('fs.write', (_, e) => {
    writes.push(e)
    return { value: undefined }
  })
  const ui = await openDiff($, 'desktop')

  await ui.press({ key: 'edit' })
  expect((await ui.find({ type: 'Input' }))?.props.value).toBe('avant\n')
  await ui.input({ key: `editor-feature-layer_feature-${FILE}`, text: 'après\n', kind: 'change' })
  await ui.press({ key: 'save' })

  expect(writes).toEqual([{ path: `${LAYER}/${FILE}`, text: 'après\n' }])
  expect(await ui.find({ type: 'Input' })).toBeUndefined()
  await ui.unmount()
})

test('un fichier changé sur le disque pendant l’édition n’est pas écrasé', async ($, on) => {
  engine(on, LAYER, { [FILE]: ['avant\n', 'écrit par un agent\n'] })
  const writes: unknown[] = []
  on('fs.write', (_, e) => {
    writes.push(e)
    return { value: undefined }
  })
  const ui = await openDiff($, 'desktop')

  await ui.press({ key: 'edit' })
  await ui.input({ key: `editor-feature-layer_feature-${FILE}`, text: 'après\n', kind: 'change' })
  await ui.press({ key: 'save' })

  expect(writes).toEqual([])
  expect((await ui.find({ type: 'Input' }))?.props.value).toBe('écrit par un agent\n')
  expect(await ui.find({ type: 'Text', text: /changé sur le disque/ })).toBeDefined()
  await ui.unmount()
})

test('sur mobile, sans champ de saisie, le panneau reste en lecture', async ($, on) => {
  engine(on, LAYER, { [FILE]: ['avant\n'] })
  const ui = await openDiff($, 'mobile')

  expect(await ui.find({ type: 'Button', key: 'edit' })).toBeUndefined()
  expect(await ui.find({ type: 'Code' })).toBeDefined()
  await ui.unmount()
})
