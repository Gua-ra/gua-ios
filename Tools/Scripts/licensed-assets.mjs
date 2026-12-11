/*
 * Copyright 2026 Gua
 *
 * SPDX-License-Identifier: AGPL-3.0-only
 * Please see LICENSE files in the repository root for full details.
 */

// The files Wallpapers/manifest.json marks "restricted", by name and by sha256, and where official builds stage them.

import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';

export const MANIFEST = 'ElementX/Resources/Wallpapers/manifest.json';
export const STAGING = 'ElementX/Resources/Wallpapers/Licensed';
export const STORE = '.licensed-store';
// Nothing under these may be tracked.
export const STAGING_DIRS = [STORE, STAGING];

export function sha256(data) {
    return crypto.createHash('sha256').update(data).digest('hex');
}

export function restrictedArtworks(root) {
    return JSON.parse(fs.readFileSync(path.join(root, MANIFEST), 'utf8')).artworks.filter((artwork) => artwork.restricted === true);
}

/** File names are lower-cased, because a case-insensitive file system treats them as the same file. */
export function restrictedFiles(root) {
    const names = new Map();
    const hashes = new Map();
    for (const artwork of restrictedArtworks(root)) {
        for (const file of new Set(Object.values(artwork.files))) {
            names.set(file.toLowerCase(), artwork.id);
            hashes.set(artwork.sha256[file], `${artwork.id} (${file})`);
        }
    }
    return { names, hashes };
}
