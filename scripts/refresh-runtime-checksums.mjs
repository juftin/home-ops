import { createHash } from "node:crypto";
import { readFile, writeFile } from "node:fs/promises";

const releasePins = new Map([
    ["pingdotgg/t3code", {
        app: "t3code",
        versionVariable: "T3CODE_VERSION",
        assets: (version) => ({
            T3CODE_X64_SHA256: `t3-${version}-linux-x64.tar.gz`,
            T3CODE_ARM64_SHA256: `t3-${version}-linux-arm64.tar.gz`,
        }),
    }],
    ["herdrdev/herdr", {
        app: "herdr",
        versionVariable: "HERDR_VERSION",
        assets: () => ({
            HERDR_X86_64_SHA256: "herdr-linux-x86_64",
            HERDR_AARCH64_SHA256: "herdr-linux-aarch64",
        }),
    }],
    ["rex", {
        app: "rex",
        versionVariable: "REX_VERSION",
    }],
]);

async function download(url) {
    const response = await fetch(url, { signal: AbortSignal.timeout(60_000) });
    if (!response.ok) {
        throw new Error(`GET ${url} returned HTTP ${response.status}`);
    }
    return response;
}

async function refreshChecksums(repository) {
    const releasePin = releasePins.get(repository);
    if (!releasePin && repository !== "devswha/ovis") {
        throw new Error(`Unknown runtime dependency: ${repository}`);
    }

    const app = releasePin?.app ?? "herdr";
    const path = `kubernetes/workloads/apps/${app}/install-runtime.sh`;
    const installer = await readFile(path, "utf8");
    const versionVariable = releasePin?.versionVariable ?? "OVIS_VERSION";
    const version = installer.match(new RegExp(`^${versionVariable}=([0-9]+\\.[0-9]+\\.[0-9]+)$`, "m"))?.[1];
    if (!version) {
        throw new Error(`Missing numeric ${versionVariable} in ${path}`);
    }

    const checksums = {};
    if (repository === "rex") {
        for (const arch of ["amd64", "arm64"]) {
            const response = await download(`https://pkgs.superlogical.com/rex/apt/dists/stable/main/binary-${arch}/Packages`);
            const index = await response.text();
            const filename = `Filename: pool/main/r/rex/rex_${version}_${arch}.deb`;
            const entry = index.split(/\r?\n\r?\n/).find((paragraph) => paragraph.split(/\r?\n/).includes(filename));
            const checksum = entry?.match(/^SHA256: ([a-f0-9]{64})$/m)?.[1];
            if (!checksum) {
                throw new Error(`Missing SHA-256 for Rex ${version} ${arch} package in the stable index`);
            }
            checksums[`REX_${arch.toUpperCase()}_SHA256`] = checksum;
        }
    } else if (releasePin) {
        const response = await download(`https://api.github.com/repos/${repository}/releases/tags/v${version}`);
        const release = await response.json();
        for (const [variable, name] of Object.entries(releasePin.assets(version))) {
            const digest = release.assets.find((asset) => asset.name === name)?.digest;
            const checksum = digest?.match(/^sha256:([a-f0-9]{64})$/)?.[1];
            if (!checksum) {
                throw new Error(`Missing SHA-256 for ${repository} v${version} asset ${name}`);
            }
            checksums[variable] = checksum;
        }
    } else {
        // Ovis installs the GitHub-generated source tarball for this tag.
        const response = await download(`https://codeload.github.com/${repository}/tar.gz/refs/tags/v${version}`);
        const hash = createHash("sha256");
        for await (const chunk of response.body) {
            hash.update(chunk);
        }
        checksums.OVIS_SHA256 = hash.digest("hex");
    }

    let updatedInstaller = installer;
    for (const [variable, checksum] of Object.entries(checksums)) {
        const assignment = new RegExp(`^${variable}=[a-f0-9]{64}$`, "gm");
        if ([...installer.matchAll(assignment)].length !== 1) {
            throw new Error(`Expected one ${variable} assignment in ${path}`);
        }
        updatedInstaller = updatedInstaller.replace(assignment, `${variable}=${checksum}`);
    }
    if (updatedInstaller !== installer) {
        await writeFile(path, updatedInstaller);
    }
}

try {
    await refreshChecksums(process.argv[2]);
} catch (error) {
    console.error(error.message);
    process.exitCode = 1;
}
