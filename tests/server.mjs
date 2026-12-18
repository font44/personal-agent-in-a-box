import assert from 'node:assert/strict'
import { execFileSync, spawn } from 'node:child_process'
import { once } from 'node:events'
import { mkdirSync, writeFileSync } from 'node:fs'
import { createServer } from 'node:http'
import { setTimeout as sleep } from 'node:timers/promises'

const wiki = '/env/wiki'
const prompts = []
const keys = []
const mock = createServer(async (req, res) => {
  if (req.method !== 'POST') return res.writeHead(405).end()
  let payload = ''
  for await (const chunk of req) payload += chunk
  const body = JSON.parse(payload)
  if (req.url === '/mcp') {
    keys.push(req.headers['x-api-key'])
    if (!('id' in body)) return res.writeHead(202).end()
    const result = body.method === 'initialize' ? {
      protocolVersion: body.params.protocolVersion,
      capabilities: { tools: {} }, serverInfo: { name: 'mock', version: '1' }
    } : { tools: [] }
    res.writeHead(200, { 'content-type': 'application/json' })
    res.end(JSON.stringify({ jsonrpc: '2.0', id: body.id, result }))
  } else {
    prompts.push(JSON.stringify(body.messages))
    res.writeHead(200, { 'content-type': 'text/event-stream' })
    res.end('data: {"choices":[{"index":0,"delta":{"role":"assistant","content":"ok"},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n')
  }
})

async function waitFor(predicate) {
  for (let i = 0; i < 150; i++) {
    if (await predicate()) return
    await sleep(100)
  }
  assert.fail(`Timed out: ${predicate}`)
}

const api = async (route, body) => {
  const response = await fetch(`http://127.0.0.1:4096/api/${route}`, {
    method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: 'Basic ' + Buffer.from('opencode:testing').toString('base64') }, body: JSON.stringify(body)
  })
  assert.equal(response.status, 200)
  return (await response.json()).data
}

mock.listen(0, '127.0.0.1')
await once(mock, 'listening')
const url = `http://127.0.0.1:${mock.address().port}`
mkdirSync(wiki)
execFileSync('git', ['init', '-q', wiki])
writeFileSync(`${wiki}/AGENTS.md`, 'wiki-specific-override')
mkdirSync(`${wiki}/.agents/skills/probe`, { recursive: true })
writeFileSync(`${wiki}/.agents/skills/probe/SKILL.md`, '---\nname: probe\ndescription: local-skill-marker\n---\nProbe')
const overrides = {
  model: 'mock/test',
  providers: { mock: {
    name: 'Mock', package: '@ai-sdk/openai-compatible',
    settings: { baseURL: `${url}/v1`, apiKey: 'test' }, models: { test: { name: 'Test' } }
  } }
}
const server = spawn(process.argv[2], [], {
  stdio: 'inherit',
  env: {
    ...process.env, OPENCODE_SERVER_PASSWORD: 'testing', EXA_API_KEY: 'probe-key',
    OPENCODE_CONFIG_CONTENT: JSON.stringify(overrides),
    EXA_MCP_URL: `${url}/mcp`
  }
})
try {
  await waitFor(() => fetch('http://127.0.0.1:4096/').then(r => r.text()).then(s => s.includes('<!doctype html>')).catch(() => false))
  const session = await api('session', {})
  assert.equal(session.location.directory, wiki)
  await api(`session/${session.id}/prompt`, { text: 'test' })
  await waitFor(() => prompts.some(p => p.includes('wiki-specific-override')))
  const prompt = prompts.find(p => p.includes('wiki-specific-override'))
  assert.match(prompt, /# Wiki assistant/)
  assert.match(prompt, /Research and shopping/)
  assert.match(prompt, /Exclude journal entries/)
  assert.doesNotMatch(prompt, /Repository development/)
  assert.match(prompt, /local-skill-marker/)
  await waitFor(() => keys.length > 0)
  assert.deepEqual([...new Set(keys)], ['probe-key'])
  const job = await api('experimental/automation', {
    sessionID: session.id, name: 'probe', trigger: { type: 'at', at: 'in 2 seconds' },
    action: { type: 'prompt', prompt: 'scheduled-probe' }
  })
  assert.equal(job.status, 'active')
  await waitFor(() => prompts.some(p => p.includes('scheduled-probe') && p.includes('wiki-specific-override')))
} finally {
  if (server.kill()) await once(server, 'exit')
  mock.closeAllConnections()
  mock.close()
}
