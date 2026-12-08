/*
 * Copyright 2026 Gua
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 * Please see LICENSE files in the repository root for full details.
 */

// Run with: node --test Tools/Scripts/stage-licensed-assets.test.mjs

import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, beforeEach, test } from 'node:test';
import { fileURLToPath } from 'node:url';

const SCRIPTS = path.dirname(fileURLToPath(import.meta.url));
const PHOTO = Buffer.from('restricted photo');

let root;
let store;
let staged;

function sha256(data) {
    return crypto.createHash('sha256').update(data).digest('hex');
}

// The script finds the manifest from its own location, so each test runs a copy inside a scratch repo.
function makeRepo() {
    root = fs.mkdtempSync(path.join(os.tmpdir(), 'stage-licensed-assets-'));
    const wallpapers = path.join(root, 'ElementX/Resources/Wallpapers');
    fs.mkdirSync(path.join(root, 'Tools/Scripts'), { recursive: true });
    fs.mkdirSync(wallpapers, { recursive: true });
    for (const script of ['stage-licensed-assets.mjs', 'licensed-assets.mjs']) {
        fs.copyFileSync(path.join(SCRIPTS, script), path.join(root, 'Tools/Scripts', script));
    }
    const photo = (id, restricted) => ({
        id,
        files: { light: `${id}.webp`, dark: `${id}.webp` },
        sha256: { [`${id}.webp`]: sha256(PHOTO) },
        ...(restricted ? { restricted: true } : {}),
    });
    const manifest = { artworks: [photo('photo-free', false), photo('photo-licensed', true)] };
    fs.writeFileSync(path.join(wallpapers, 'manifest.json'), JSON.stringify(manifest, null, 2));

    store = path.join(root, 'store');
    fs.mkdirSync(path.join(store, 'wallpapers'), { recursive: true });
    fs.writeFileSync(path.join(store, 'wallpapers/photo-licensed.webp'), PHOTO);
    staged = path.join(wallpapers, 'Licensed');
}

function run(args, env = {}) {
    const childEnv = { ...process.env, ...env };
    if (!('GUA_LICENSED_ASSETS_DIR' in env)) {
        delete childEnv.GUA_LICENSED_ASSETS_DIR;
    }
    return spawnSync(process.execPath, [path.join(root, 'Tools/Scripts/stage-licensed-assets.mjs'), ...args], { env: childEnv, encoding: 'utf8' });
}

function stagedFiles() {
    return fs.existsSync(staged) ? fs.readdirSync(staged) : [];
}

beforeEach(makeRepo);
afterEach(() => fs.rmSync(root, { recursive: true, force: true }));

test('copies the restricted files from the store', () => {
    const result = run(['--dir', store]);
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(stagedFiles(), ['photo-licensed.webp']);
    assert.deepEqual(fs.readFileSync(path.join(staged, 'photo-licensed.webp')), PHOTO);
});

test('reads the store from GUA_LICENSED_ASSETS_DIR', () => {
    const result = run(['--require'], { GUA_LICENSED_ASSETS_DIR: store });
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(stagedFiles(), ['photo-licensed.webp']);
});

test('fails when a file is missing from the store', () => {
    fs.rmSync(path.join(store, 'wallpapers/photo-licensed.webp'));
    const result = run(['--dir', store]);
    assert.equal(result.status, 1);
    assert.match(result.stderr, /photo-licensed\.webp is missing/);
    assert.deepEqual(stagedFiles(), []);
});

test('fails when a file does not match the manifest', () => {
    fs.writeFileSync(path.join(store, 'wallpapers/photo-licensed.webp'), 'another photo');
    const result = run(['--dir', store]);
    assert.equal(result.status, 1);
    assert.match(result.stderr, /manifest\.json pins/);
    assert.deepEqual(stagedFiles(), []);
});

test('omits the restricted files without a store and clears an earlier staging', () => {
    assert.equal(run(['--dir', store]).status, 0);
    const result = run([]);
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /no licensed asset store; omitting photo-licensed/);
    assert.deepEqual(stagedFiles(), []);
});

test('fails without a store under --require', () => {
    const result = run(['--require']);
    assert.equal(result.status, 1);
    assert.match(result.stderr, /no licensed asset store/);
    assert.deepEqual(stagedFiles(), []);
});

test('prefers --dir to GUA_LICENSED_ASSETS_DIR', () => {
    const result = run(['--dir', store], { GUA_LICENSED_ASSETS_DIR: path.join(root, 'missing') });
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(stagedFiles(), ['photo-licensed.webp']);
});

test('rejects unknown arguments', () => {
    assert.equal(run(['--dir']).status, 2);
    assert.equal(run(['--dir', '--require']).status, 2);
    assert.equal(run(['--force']).status, 2);
});
