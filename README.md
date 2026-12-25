# cl-stack-impeller

[Impeller](https://github.com/flutter/flutter/tree/master/engine/src/flutter/impeller),
the 2D renderer behind Flutter, through its standalone C interface
(`impeller.h`), with the shared library shipped as
[cl-repository](https://github.com/egao1980/cl-repository) platform overlays.
The library is loaded at ASDF load.

**Status: natives only.** The repository holds the pinned library for
`windows-amd64`, the header it was built with and the script that fetches and
checks both. The CFFI binding is not written yet and nothing is published.

The Lisp code is MIT. The bundled library is BSD 3-clause (the Flutter
Authors) with third-party code compiled in (Skia, HarfBuzz, ICU, FreeType and
others): see [NOTICE](NOTICE) and
[LICENSES/flutter-engine-LICENSE.txt](LICENSES/flutter-engine-LICENSE.txt),
the Flutter engine's licence file of the pinned commit. Portions of this
software are copyright The FreeType Project (www.freetype.org).

| | |
|--|--|
| ASDF | `cl-stack-impeller` |
| GHCR | `ghcr.io/egao1980/cl-systems/cl-stack-impeller:<impeller-ver>.<rev>` (not published yet) |
| Tracks | [egao1980/cl-stack#1201](https://github.com/egao1980/cl-stack/issues/1201) (slice UI1) |
| Upstream | Flutter 3.50.4, engine commit `9cd60c2018612c4602571f959abc20236181c996`, Impeller interop version 1.4.0, **prebuilt by Flutter's CI** |
| Contract | [ui.md, "Self-drawn backend on Impeller (UI)"](https://github.com/egao1980/cl-stack/blob/main/docs/capabilities/ui.md#self-drawn-backend-on-impeller-ui) |

## Platforms

| OS | Arch | State |
|----|------|-------|
| windows | amd64 | library staged by `scripts/fetch-impeller.ps1` |
| linux, darwin | | later (slice UI6) |

## What is fetched

Impeller is not built here: a source build is the Flutter engine. The library
is the engine CI's own artifact for one engine commit, taken byte for byte.

| | |
|--|--|
| Archive | `https://storage.googleapis.com/flutter_infra_release/flutter/9cd60c2018612c4602571f959abc20236181c996/windows-x64/impeller_sdk.zip` |
| Size | 108142797 bytes |
| SHA-256 | `2393bd4b2141c1cef7da06f763e6328645cbe0be03057dc9385fb4f38fa248df` (the subject digest of the SLSA provenance published beside it, `impeller_sdk.zip.intoto.jsonl`) |
| MD5 (bucket metadata) | `gfRJ14FWO0T9lvF0fQ3K+w==` (base64) |
| Taken from it | `lib/impeller.dll` (6887424 bytes, SHA-256 `2efaac09fcbd346a2e930ca34ae0004ca3d36368aee8abd84e6d3bfb5577fc29`), `include/impeller.h`, `LICENSE.sdk.md` |

`scripts/fetch-impeller.ps1` checks the archive against the size and both
digests before it opens it, and the two files against their own, and stops on
a mismatch. The DLL imports `KERNEL32.dll`, `USER32.dll` and `SHLWAPI.dll`
only. Its debug information is a separate file that the archive does not
hold, so there is nothing to strip.

What the Windows library has, read from it on 2026-12-25:

- 176 exported functions; the header states version 1.4.0 and
  `ImpellerGetVersion` answers the same.
- OpenGL ES and Vulkan are compiled in; Metal is not (its constructor is
  exported and answers NULL).
- No OpenGL ES implementation is bundled: the caller makes a context current
  and hands over a function resolver.

Checked with a C program on Windows 11, NVIDIA GeForce RTX 3060 (the driver's
own "OpenGL ES 3.2 NVIDIA 610.88" context made by SDL 3.4.22, no ANGLE): a
paragraph laid out with no window and no graphics context; a display list
drawn into a framebuffer the program owns and read back with `glReadPixels`
(the rectangle's 10000 pixels have the colour given, the rest is white or
text); a Vulkan context created. In the pixels read back the first row is the
bottom of the picture.

## Consumer

```lisp
(asdf:load-system "cl-stack-impeller")   ; finds and opens the Impeller library
```

The library is looked for in `$CL_STACK_IMPELLER_NATIVE`, then `native/` (the
installed overlay), then `lib/<os>-<arch>/` (a checkout). It is not optional
and there is no fall-back to a system library.

## Stage the native library locally

```powershell
.\scripts\fetch-impeller.ps1            # → lib\windows-amd64\impeller.dll
.\scripts\fetch-impeller.ps1 -Vendor    # also refreshes vendor\impeller\
```
