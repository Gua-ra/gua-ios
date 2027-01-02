/*
 * Copyright 2026 Gua
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 * Please see LICENSE files in the repository root for full details.
 */

// Run with: node --test Tools/Scripts/check-licensed-tree.test.mjs

import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { after, describe, it } from 'node:test';
import { fileURLToPath } from 'node:url';

const SCRIPTS = path.dirname(fileURLToPath(import.meta.url));
const LOCKED = Buffer.from('licensed bytes');
const LOCKED_SHA = crypto.createHash('sha256').update(LOCKED).digest('hex');
const WALLPAPERS = 'ElementX/Resources/Wallpapers';
const roots = [];
after(() => roots.forEach((root) => fs.rmSync(root, { recursive: true, force: true })));

function repo() {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'gua-check-licensed-tree-'));
    roots.push(root);
    const write = (rel, data) => {
        fs.mkdirSync(path.dirname(path.join(root, rel)), { recursive: true });
        fs.writeFileSync(path.join(root, rel), data);
    };
    const git = (...args) => execFileSync('git', ['-c', 'core.hooksPath=/dev/null', ...args], { cwd: root, stdio: 'pipe' });
    for (const script of ['check-licensed-tree.mjs', 'licensed-assets.mjs']) {
        write(`Tools/Scripts/${script}`, fs.readFileSync(path.join(SCRIPTS, script)));
    }
    write(`${WALLPAPERS}/manifest.json`, JSON.stringify({
        artworks: [
            { id: 'free', files: { light: 'free.webp', dark: 'free.webp' }, sha256: { 'free.webp': '00' } },
            { id: 'locked', files: { light: 'locked.webp', dark: 'locked.webp' }, sha256: { 'locked.webp': LOCKED_SHA }, restricted: true },
        ],
    }));
    write(`${WALLPAPERS}/free.webp`, 'free bytes');
    write('.gitignore', `/.licensed-store/\n/${WALLPAPERS}/Licensed/\n`);
    write(`${WALLPAPERS}/Licensed/locked.webp`, LOCKED);
    write('.licensed-store/wallpapers/locked.webp', LOCKED);
    git('init', '-q');
    git('add', '.');
    return { root, write, git };
}

function check(root) {
    return spawnSync(process.execPath, [path.join(root, 'Tools/Scripts/check-licensed-tree.mjs')], { encoding: 'utf8' });
}

describe('check-licensed-tree.mjs', () => {
    it('passes when licensed files exist only in ignored staging directories', () => {
        const r = repo();
        const run = check(r.root);
        assert.equal(run.status, 0, run.stderr);
        assert.match(run.stdout, /Checked 5 tracked files against 1 restricted file/);
    });

    it("fails when a tracked file has the name of a restricted file, regardless of directory or case", () => {
        for (const rel of ['docs/locked.webp', 'ElementX/Resources/Assets.xcassets/LOCKED.WEBP']) {
            const r = repo();
            r.write(rel, 'other bytes');
            r.git('add', rel);
            const run = check(r.root);
            assert.equal(run.status, 1, rel);
            assert.match(run.stderr, new RegExp(`${rel.replace(/\./g, '\\.')} has the same name as a file of the restricted artwork locked`));
        }
    });

    it("fails when a tracked file has the content of a restricted file under another name", () => {
        const r = repo();
        r.write('art/renamed.png', LOCKED);
        r.git('add', 'art/renamed.png');
        const run = check(r.root);
        assert.equal(run.status, 1);
        assert.match(run.stderr, /art\/renamed\.png has the same content as the restricted artwork locked \(locked\.webp\)/);
    });

    it("fails when a tracked Git LFS pointer references the content of a restricted file", () => {
        const r = repo();
        r.write('PreviewTests/Sources/__Snapshots__/pointer.png', `version https://git-lfs.github.com/spec/v1\noid sha256:${LOCKED_SHA}\nsize ${LOCKED.length}\n`);
        r.git('add', 'PreviewTests/Sources/__Snapshots__/pointer.png');
        const run = check(r.root);
        assert.equal(run.status, 1);
        assert.match(run.stderr, /pointer\.png has the same content as the restricted artwork locked/);
    });

    it('fails when a file in a staging directory is tracked', () => {
        for (const rel of [`${WALLPAPERS}/Licensed/other.webp`, '.licensed-store/README.md']) {
            const r = repo();
            r.write(rel, 'anything');
            r.git('add', '-f', rel);
            const run = check(r.root);
            assert.equal(run.status, 1, rel);
            assert.match(run.stderr, /is in (ElementX\/Resources\/Wallpapers\/Licensed|\.licensed-store), where only official builds stage licensed files/);
        }
    });

    it('exits with status 2 when the manifest is missing', () => {
        const r = repo();
        fs.rmSync(path.join(r.root, WALLPAPERS, 'manifest.json'));
        const run = check(r.root);
        assert.equal(run.status, 2);
        assert.match(run.stderr, /could not check the tree/);
    });
});
