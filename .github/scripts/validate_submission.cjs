const {mkdtempSync, writeFileSync} = require('node:fs');
const {execFileSync} = require('node:child_process');
const {join} = require('node:path');
const os = require('node:os');

// Card packs and their art since 0.10, custom effects (effect-<sha256>.json) since 0.18; single cards stay readable for pull requests opened earlier.
const ALLOWED = /^submissions\/inbox\/(pack-[0-9a-f]{12}\.pack\.json|pack-[0-9a-f]{12}-[0-9a-f]{12}\.png|effect-[0-9a-f]{64}\.json|card-[0-9a-f]{12}\.(card\.json|png))$/;
// A full pack is 20 cards, 20 pieces of art, up to 24 effects and the pack file itself.
const MAX_FILES = 70;
const MAX_BYTES = 2 * 1024 * 1024;
const fence = text => '```text\n' + String(text).replaceAll('```', "'''") + '\n```';

// The plugin reads this comment, so it must stay on one line and be written only by this workflow.
const marker = (sha, status) => `<!-- chao-validation sha:${sha} status:${status} -->`;

async function resultComment({github, owner, repo, number}) {
  const comments = await github.paginate(github.rest.issues.listComments, {owner, repo, issue_number: number, per_page: 100});
  return comments.find(comment => comment.user?.login === 'github-actions[bot]' && comment.body.startsWith('<!-- chao-validation'));
}

async function publishResult({github, owner, repo, number, sha, status, text}) {
  const existing = await resultComment({github, owner, repo, number});
  const body = `${marker(sha, status)}\n${text}`;
  if (existing) await github.rest.issues.updateComment({owner, repo, comment_id: existing.id, body});
  else await github.rest.issues.createComment({owner, repo, issue_number: number, body});
}

async function issueFor({github, owner, repo, title}) {
  const open = await github.paginate(github.rest.issues.listForRepo, {owner, repo, state: 'open', creator: 'github-actions[bot]', per_page: 100});
  return open.find(issue => issue.title === title);
}

/** Checks every open pull request that touches submissions/inbox and has no result for its latest commit. */
module.exports = async ({github, context, core}) => {
  const {owner, repo} = context.repo;
  const pulls = await github.paginate(github.rest.pulls.list, {owner, repo, state: 'open', per_page: 100});
  const failed = [];
  for (const pr of pulls) {
    try {
      const done = await resultComment({github, owner, repo, number: pr.number});
      if (done?.body.startsWith(`<!-- chao-validation sha:${pr.head.sha} `)) continue;
      const files = await github.paginate(github.rest.pulls.listFiles, {owner, repo, pull_number: pr.number, per_page: 100});
      if (!files.some(file => file.filename.startsWith('submissions/inbox/'))) continue;
      if (!await validate({github, owner, repo, core, pr, files})) failed.push(`#${pr.number}`);
    } catch (error) {
      // One broken pull request must not keep the others waiting.
      failed.push(`#${pr.number}`);
      core.error(`#${pr.number}: ${error.message}`);
    }
  }
  if (failed.length) core.setFailed(`Validation failed: ${failed.join(', ')}`);
};

async function validate({github, owner, repo, core, pr, files}) {
  const title = `[报错] 卡牌提交 #${pr.number} 校验失败`;
  const errors = [], notes = [];

  const directory = mkdtempSync(join(os.tmpdir(), 'submission-'));
  const cards = [];
  if (files.length > MAX_FILES) errors.push(`一次最多提交 ${MAX_FILES} 个文件。`);
  for (const file of files.slice(0, MAX_FILES)) {
    if (!ALLOWED.test(file.filename) || file.status === 'removed') {
      errors.push(`不允许修改这个路径：${file.filename}`);
      continue;
    }
    // Blobs serve files above the 1 MiB contents-API cutoff; the size is checked before writing.
    // Read through this repository's pull request network: the fork may have been deleted since.
    const {data} = await github.rest.git.getBlob({owner: pr.head.repo?.owner.login ?? owner, repo: pr.head.repo?.name ?? repo, file_sha: file.sha});
    if (data.size > MAX_BYTES) {
      errors.push(`文件过大：${file.filename}`);
      continue;
    }
    const target = join(directory, file.filename.split('/').pop());
    writeFileSync(target, Buffer.from(data.content, 'base64'));
    // Art and effects go to the validator too, so a file that belongs to no card in the pack is rejected.
    cards.push(target);
  }
  if (!cards.some(path => path.endsWith('.pack.json') || path.endsWith('.card.json'))) errors.push('没有找到 pack-*.pack.json 卡包文件。');

  if (cards.length) {
    let output;
    try {
      output = execFileSync('node', ['tools/library/validate_submission.mjs', ...cards], {encoding: 'utf8'});
    } catch (failure) {
      output = failure.stdout;
      if (!output) errors.push(`校验程序异常：${failure.message}`);
    }
    if (output) for (const result of JSON.parse(output).results) {
      for (const message of result.errors) errors.push(`${result.file}: ${message}`);
      notes.push(...(result.notes ?? []));
    }
  }

  const existing = await issueFor({github, owner, repo, title});
  if (!errors.length) {
    if (existing) {
      await github.rest.issues.createComment({owner, repo, issue_number: existing.number, body: `PR 最新提交 ${pr.head.sha.slice(0, 7)} 已通过校验。`});
      await github.rest.issues.update({owner, repo, issue_number: existing.number, state: 'closed'});
    }
    await publishResult({github, owner, repo, number: pr.number, sha: pr.head.sha, status: 'ok', text: ['校验通过，等待维护者审核。', ...notes].join('\n\n')});
    core.info(`#${pr.number} is valid.`);
    return true;
  }

  const body = `PR #${pr.number} 的卡牌没有通过校验（提交 ${pr.head.sha.slice(0, 7)}）。\n\n${fence(errors.join('\n'))}`;
  let issueNumber = existing?.number;
  if (existing) {
    await github.rest.issues.createComment({owner, repo, issue_number: existing.number, body});
  } else {
    const created = await github.rest.issues.create({owner, repo, title, body});
    issueNumber = created.data.number;
  }
  await publishResult({github, owner, repo, number: pr.number, sha: pr.head.sha, status: 'failed', text: `校验未通过，详情见 #${issueNumber}。修改后重新提交会自动复查。\n\n${fence(errors.join('\n'))}`});
  core.info(`#${pr.number} is invalid, see issue #${issueNumber}.`);
  return false;
}
