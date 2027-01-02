#!/usr/bin/env node
/*
 * Copyright 2026 Gua
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 * Please see LICENSE files in the repository root for full details.
 */

// Copies the files of the artworks Wallpapers/manifest.json marks "restricted" from the private licensed asset
// store into Wallpapers/Licensed, which ships with the app. Each file must match the manifest's sha256. Without
// a store it stages nothing, and the app shows those artworks' fallbacks.
//
//   node Tools/Scripts/stage-licensed-assets.mjs [--require] [--dir <store>]
//
// --dir overrides GUA_LICENSED_ASSETS_DIR. --require fails when there is no store, as official builds must.
// Exit codes: 0 staged or skipped, 1 store missing or wrong, 2 bad arguments. Nothing outside Wallpapers/Licensed
// is written.

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { MANIFEST, STAGING, restrictedArtworks, sha256 } from './licensed-assets.mjs';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const ENV = 'GUA_LICENSED_ASSETS_DIR';

function parseArgs(argv) {
    const args = { require: false, dir: null };
    for (let i = 0; i < argv.length; i++) {
        if (argv[i] === '--require') {
            args.require = true;
        } else if (argv[i] === '--dir' && argv[i + 1] && !argv[i + 1].startsWith('--')) {
            args.dir = argv[++i];
        } else {
            return null;
        }
    }
    return args;
}

function main() {
    const args = parseArgs(process.argv.slice(2));
    if (!args) {
        console.error('usage: node Tools/Scripts/stage-licensed-assets.mjs [--require] [--dir <store>]');
        return 2;
    }
    const restricted = restrictedArtworks(ROOT);
    const ids = restricted.map((artwork) => artwork.id).join(', ') || 'nothing';
    const files = new Map(restricted.flatMap((artwork) => Object.values(artwork.files).map((file) => [file, artwork.sha256[file]])));

    const staging = path.join(ROOT, STAGING);
    fs.rmSync(staging, { recursive: true, force: true });

    const store = args.dir || process.env[ENV] || null;
    if (!store) {
        if (args.require) {
            console.error(`no licensed asset store: set ${ENV} or pass --dir`);
            return 1;
        }
        console.log(`no licensed asset store; omitting ${ids}`);
        return 0;
    }

    // Every file is checked before any is copied, so a failure never leaves a partial set behind.
    const sources = [];
    for (const [file, expected] of files) {
        const source = path.join(store, 'wallpapers', file);
        if (!fs.existsSync(source)) {
            console.error(`${source} is missing`);
            return 1;
        }
        const actual = sha256(fs.readFileSync(source));
        if (actual !== expected) {
            console.error(`${source}: sha256 ${actual}, ${MANIFEST} pins ${expected}`);
            return 1;
        }
        sources.push([source, path.join(staging, file)]);
    }
    fs.mkdirSync(staging, { recursive: true });
    for (const [source, target] of sources) {
        fs.copyFileSync(source, target);
    }
    console.log(`staged ${sources.length} licensed file(s) for ${ids} into ${STAGING}`);
    return 0;
}

process.exitCode = main();
