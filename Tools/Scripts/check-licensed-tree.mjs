#!/usr/bin/env node
/*
 * Copyright 2026 Gua
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 * Please see LICENSE files in the repository root for full details.
 */

// Fails if git tracks a licensed file: a file with the name of a file Wallpapers/manifest.json marks
// "restricted", a file with the bytes of one under any name, or anything in a staging folder.
//
//   node Tools/Scripts/check-licensed-tree.mjs
//
// Exit codes: 0 nothing found, 1 found something, 2 could not check.

import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { MANIFEST, STAGING_DIRS, restrictedFiles, sha256 } from './licensed-assets.mjs';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');

// A checkout without Git LFS holds pointer files, whose oid is the sha256 of the real content.
function lfsOid(bytes) {
    if (bytes.length > 1024) {
        return null;
    }
    const text = bytes.toString('utf8');
    return text.startsWith('version https://git-lfs.github.com/spec/') ? /^oid sha256:([0-9a-f]{64})$/m.exec(text)?.[1] ?? null : null;
}

function findings(root) {
    const { names, hashes } = restrictedFiles(root);
    const tracked = execFileSync('git', ['ls-files', '-z'], { cwd: root, maxBuffer: 1 << 28 }).toString('utf8').split('\0').filter(Boolean);
    const found = [];
    for (const file of tracked) {
        const staging = STAGING_DIRS.find((dir) => file.startsWith(`${dir}/`));
        if (staging) {
            found.push(`${file} is in ${staging}, where only official builds stage licensed files`);
            continue;
        }
        const name = names.get(path.posix.basename(file).toLowerCase());
        if (name) {
            found.push(`${file} has the name of a file of ${name}, which is restricted`);
            continue;
        }
        // Symlinks and files deleted from the working tree have no bytes of their own to compare.
        const stat = fs.lstatSync(path.join(root, file), { throwIfNoEntry: false });
        if (!stat?.isFile()) {
            continue;
        }
        const bytes = fs.readFileSync(path.join(root, file));
        const match = hashes.get(sha256(bytes)) || hashes.get(lfsOid(bytes));
        if (match) {
            found.push(`${file} has the bytes of ${match}, which is restricted`);
        }
    }
    return { found, checked: tracked.length, restricted: names.size };
}

function main() {
    let result;
    try {
        result = findings(ROOT);
    } catch (error) {
        console.error(`could not check the tree: ${error.message}`);
        return 2;
    }
    if (result.found.length) {
        for (const line of result.found) {
            console.error(line);
        }
        console.error(`Licensed artwork belongs only in the private store; see ${MANIFEST} and Tools/Scripts/README.md.`);
        return 1;
    }
    console.log(`${result.checked} tracked files hold none of the ${result.restricted} restricted file(s)`);
    return 0;
}

process.exitCode = main();
