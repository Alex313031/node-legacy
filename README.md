# <img src="assets/node-mascot.svg" height="38"> Nodejs for Legacy Windows <img src="assets/WinXP_Logo.svg" height="36"/>

This is a build script and [patches](./patches/README.md) to produce builds of up-to-date [Nodejs](https://nodejs.org) supporting legacy
versions of Windows (XP/Vista/7/8/8.1). One binary runs on every Windows NT release from XP to 11.

![Node 24.22.3 running on Windows XP SP3](./assets/xp_screenshot.png)

*Nodejs 24.22.3 on Windows XP SP3.

## Synopsis
Previous people have maintained forks of Node that work on Windows 7+, myself included, but they
were incomplete, stopped at Node 20, and didn't support XP or Vista. This repo remedies that.

## Download
Release artifacts are served at [Releases](https://github.com/Alex313031/node-legacy/releases).

## Building
`build_node.sh` is used for cloning, patching, and building Nodejs. It runs on Windows, from Git Bash,
and needs Git, Python 3.9+, NASM, and Visual Studio 2022 with the ClangCL toolset and Windows SDK
10.0.22621.x. Packaging with `--dist` also needs `7z` on `PATH`, and [NSIS](https://nsis.sourceforge.io) 3
for the `setup.exe`.

```shell
./build_node.sh x64            # clone Node, apply the patches, build
./build_node.sh x86 --dist     # build and package into dist/
./build_node.sh --help         # everything else
```

`node.exe` ends up under `src/out/`. `--dist` puts the same `.zip` upstream publishes in `dist/`,
with a zip of the symbols and two installers. The `.msi` is upstream's, and runs on Vista and
later. `node-<version>-<arch>-setup.exe` is built from [installer/node.nsi](./installer/node.nsi)
and installs the same things on every system from XP up; it is the one for XP and Server 2003.

[test/node_test.js](./test/node_test.js) is a smoke test for the result. It needs nothing but the
`node.exe` it is run with: `node node_test.js`.

## About
This repo used to be a subdirectory of [Electron Legacy](https://github.com/Alex313031/electron-legacy),
since Electron embeds Nodejs, but is now it's own repo, and included as a Git submodule in electron-legacy
now. This repo contains patches that are only applied during an Electron build, as well as the full set
for a full standalone Node binary and installer.

## License
This repo is licensed under the [BSD-3 Clause License](./LICENSE.md).
