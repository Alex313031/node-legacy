# Patches

Two lists over one set of patches, because they serve two builds.

| List | Read by | Applied in |
|------|---------|------------|
| `standalone_series` | `build_node.sh`, in this repo | `src/node/`, a clone of Node at the tag the script names |
| `series` | `build.sh` in [electron-legacy](https://github.com/Alex313031/electron-legacy), where this repo is the submodule `patches/node` | `src/third_party/electron_node/`, Electron's copy of Node |

`standalone_series` is the complete list for building Node by itself.
`series` is the part of it that Electron's GN build of Node can use: the
source fixes. It leaves out everything for Node's own GYP build (`node.gyp`,
`common.gypi`, `vcbuild.bat`). Those must stay out. Electron never builds
through those files, but its configure step does load `node.gyp`, and the
winwrap dependency the standalone patches add there names a
`deps/winwrap/winwrap.gyp` that an Electron checkout does not have.

A patch both builds need goes in both files. `build_node.sh` warns about a
patch that is in `series` but not in `standalone_series`, or in neither.

The patches are flat, with a two-digit `NN-` prefix, and the number is the
order they are applied in. The shared patches come first, so `series` is the
start of `standalone_series`. A new patch for both builds therefore means
renumbering the standalone ones after it, and the references to them: patches
name each other in their headers, and `test/node_test.js` cites them by
number.

Patches are byte-exact, and some contain CRLF lines on purpose. See
`.gitattributes`, and do not let an editor normalize line endings in them.

## Header

Every patch starts with a plain-text header, which `git apply` ignores:

```
Title: <what it does>
Origin: <where it came from>
```

`Origin: electron-legacy (this repo)` in a header dates from when these
patches lived in that repository. It means the patch was written for this
project and not imported from somewhere else.

## Changing a patch

Both builds leave the patches in the tree as uncommitted changes, so
`git diff` in a patched checkout shows every patch's edits to a file, not
only yours. Copy the file first, make the change, and `diff -u` the two, then
put `diff --git a/<path> b/<path>` on top. electron-legacy's
`patches/README.md` has the long version of why.

A change to anything listed in `series` changes what electron-legacy applies.
That repo pins this one by commit, so nothing moves there until its submodule
is updated.
