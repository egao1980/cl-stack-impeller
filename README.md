# cl-stack-impeller

[Impeller](https://github.com/flutter/flutter/tree/master/engine/src/flutter/impeller),
the 2D renderer behind Flutter, through its standalone C interface
(`impeller.h`): the shared library as
[cl-repository](https://github.com/egao1980/cl-repository) platform overlays,
and a CFFI binding generated from the header. It is the drawing layer under
`ui-backend-impeller`, the self-drawn backend of `ui-protocol`. Applications do
not call it: they use `ui-protocol`. It is for people who write or debug a UI
backend.

**Status:** Windows x86-64 with SBCL. The only overlay taken and published is `windows-amd64`; Linux and macOS are not built.

The Lisp code is MIT. The bundled library is BSD 3-clause (the Flutter
Authors) with third-party code compiled in (Skia, HarfBuzz, ICU, FreeType and
others): see [NOTICE](NOTICE) and
[LICENSES/flutter-engine-LICENSE.txt](LICENSES/flutter-engine-LICENSE.txt),
the Flutter engine's licence file of the pinned commit. Portions of this
software are copyright The FreeType Project (www.freetype.org).

| | |
|--|--|
| ASDF | `cl-stack-impeller` (and `cl-stack-impeller/generator`, a development tool) |
| Version | `1.4.0.0`: Impeller interop 1.4.0 plus the package revision |
| GHCR | `ghcr.io/egao1980/cl-systems/cl-stack-impeller:1.4.0.0` |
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

## Loading

```lisp
(asdf:load-system "cl-stack-impeller")
```

This loads the library by absolute path and checks its version
(`ImpellerGetVersion`) against the header the bindings were generated from:
Impeller refuses a context to a caller of another version. There is no `load-*`
or `ensure-*` call to make. The search order is `$CL_STACK_IMPELLER_NATIVE`,
`native/` (the installed overlay), `lib/<os>-<arch>/` (a checkout). `PATH` and a
system library are never used.

With no library the load ends in the error
`cl-stack-impeller:impeller-library-not-found`. Its report names the platform,
the overlay and the files tried. Its restarts are `use-value` (a library file to
load), `cl-stack-impeller:retry` (search again) and `continue` (go on without the
library). A file given to `use-value` that does not exist signals the error
again, with the same restarts.

The system depends on no window library. The caller makes an OpenGL ES 3 context
current, for example with
[cl-stack-sdl3](https://github.com/egao1980/cl-stack-sdl3), and passes a
resolver: a function of a GL function's name that returns its address.

## Two packages

- `cl-stack-impeller.ffi` is generated (`src/bindings.lisp`) and never edited by
  hand: one function per prototype of `impeller.h` (all 176), one constant per
  enum member and integer macro and `+impeller-version+` (89), one foreign struct
  per struct with members (14), `(impeller-bindings)` (an alist of C name and
  symbol in header order) and `(impeller-header-version)`.
  - Names: `ImpellerPaintNew` is `impeller-paint-new`, `ImpellerISize` is
    `(:struct impeller-i-size)`. A constant loses the leading `k`:
    `kImpellerBlendModeSourceATop` is `+impeller-blend-mode-source-a-top+`. Slots
    are keywords: `color_space` is `:color-space`.
  - Types: `bool` is T / NIL; a `const char *` parameter is `:string` (to pass
    NULL, pass `(cffi:null-pointer)`); an enum is `:int`; every handle, callback
    and other pointer is `:pointer`.
  - The functions are raw calls: they mask no float traps and check nothing.
- `cl-stack-impeller` is written by hand:

| Name | Does |
|------|------|
| `(impeller-platform)` | the overlay pair of this image, such as `"windows-amd64"` |
| `(impeller-library-path)` | the library file that was loaded, or NIL |
| `(load-impeller-library &key directory)` | loads the library and returns its path; with `directory`, looks only there |
| `(check-impeller-version &optional expected)` | the library's version when it equals `expected` and the library is of the header's variant, else `impeller-version-mismatch` (restart `continue`) |
| `(with-impeller-float-traps &body)`, `(call-with-impeller-float-traps thunk)` | run with `:invalid :divide-by-zero :overflow :inexact` masked |
| `(with-impeller-handles ((variable type form)...) &body)` | binds handles in order, as `let*`, declarations included; releases each once on every way out, the last made first |
| `(make-opengl-es-context resolver)` | an Impeller context on the current OpenGL ES context; the caller releases it |
| `(with-opengl-es-context (variable resolver) &body)` | the same around a body: releases the context and deletes the framebuffers Impeller leaves behind, on every way out |
| `(delete-leftover-framebuffers resolver &key keep)` | that deletion alone, for a context released by hand: every framebuffer of the GL context but the names in `keep`; how many |
| `(make-framebuffer resolver width height)` | a `framebuffer` (RGBA8, depth 24, stencil 8), left bound; `framebuffer-name`, `framebuffer-width`, `framebuffer-height` read it |
| `(bind-framebuffer fb)`, `(unbind-framebuffer fb)` | bind it, or framebuffer 0 (the window's). To bind a destroyed one is `impeller-framebuffer-destroyed` |
| `(read-framebuffer fb)` | its pixels: a fresh octet array `(height width 4)`, row 0 the top, RGBA. A destroyed one is `impeller-framebuffer-destroyed` |
| `(destroy-framebuffer fb)` | deletes its GL objects: T, or NIL when that is done already |
| `(save-layer builder bounds &key paint backdrop)` | starts an offscreen layer. `bounds` (a pointer to an `ImpellerRect`) is required: NIL or NULL is `impeller-null-argument`, where the generated function would fault |
| `(glyph-bounds glyph-info)` | the box of a glyph's cluster in its paragraph, four values: across, down, width, height |

The type of a handle is a keyword, the C type without `Impeller`: `:paint`,
`:display-list-builder`. A form that gives NULL signals `impeller-call-error`. Its
`impeller-call-error-function` is a string: the C name of the generated function
when the form is a direct call of one, else the form as text. A GL function the
resolver does not have, an incomplete framebuffer and a `glReadPixels` that GL
refuses signal it too, with the GL function's name. `bind-framebuffer` and
`read-framebuffer` signal `impeller-framebuffer-destroyed` (reader
`impeller-framebuffer-destroyed-framebuffer`) for a destroyed framebuffer, before
any GL call. Every condition is an `impeller-error`.

```lisp
;; An OpenGL ES 3 context is current; RESOLVER finds its functions.
(cl-stack-impeller:with-impeller-float-traps
  (cl-stack-impeller:with-impeller-handles
      ((context :context (cl-stack-impeller:make-opengl-es-context resolver))
       (paint :paint (cl-stack-impeller.ffi:impeller-paint-new)))
    ...))
```

- The resolver is called only before `make-opengl-es-context` or
  `make-framebuffer` returns. It must not unwind. An error it signals inside
  `make-opengl-es-context` is held until Impeller has returned and is signalled
  again from there.
- `make-framebuffer` leaves texture 0 and renderbuffer 0 bound. When it signals
  because the framebuffer is incomplete (a size the driver refuses, for example),
  GL keeps the driver's error for `glGetError`.
- `read-framebuffer` sets the pixel-pack state it needs (`GL_PACK_*` and the pack
  buffer) and puts back what it found. To tell whether the read failed it first
  takes the errors that earlier GL calls left: read `glGetError` before it if you
  want them.
- One image holds one Impeller library: asking for a second, different file is an
  `impeller-error`.

## Threading and release order

- An OpenGL ES Impeller context is created, used and released on one thread, the
  one whose GL context is current. So are the framebuffer functions. A typography
  context belongs to one thread at a time. The binding does not check either.
- Mask float traps around each call of a generated function
  (`with-impeller-float-traps`). The functions of `cl-stack-impeller` mask their
  own. `with-impeller-handles` masks the releases only: its forms and its body run
  with the caller's traps, so put `with-impeller-float-traps` around the whole, as
  in the example above.
- **Release every Impeller object, the context included, before the GL context
  and the window go**, and a Vulkan context before the Vulkan loader is unloaded.
  Destroy a framebuffer before its GL context. An Impeller context that outlives
  its GL context can end the Lisp process seconds later, with no condition.
- **End a session with `with-opengl-es-context`**, or call
  `delete-leftover-framebuffers` between the release of the Impeller context and the
  end of the GL context. Impeller draws a layer into a framebuffer of its own and
  keeps it when its context is released; the driver seen here (below) then ends the
  process, with an access violation, when the GL context is destroyed (#4). The
  GL context must still be current. Framebuffer names are searched up to 4096.

## What was seen from Lisp

On 2026-12-25, Windows 11, NVIDIA GeForce RTX 3060, SBCL 2.6.11:

- The driver's own OpenGL ES profile works, with no ANGLE: `GL_VERSION` is
  `OpenGL ES 3.2 NVIDIA 610.88`. A Vulkan context is created and released too.
- `impeller.dll` is 6887424 bytes.
- The first frame was read back 85 ms after the frame test began, in a run of
  `cl-repo.cmd test`: SDL start, window, both contexts, text layout, drawing and
  read-back.
- `ImpellerGlyphInfoGetGraphemeClusterBounds` of 1.4.0 fills its rect with the two
  origins exchanged: `x` holds the distance down and `y` the distance across
  (`width` and `height` are right). `glyph-bounds` corrects it, the generated
  function does not. A test fails when a new library changes it.

## Stage the native library locally

```powershell
.\scripts\fetch-impeller.ps1            # → lib\windows-amd64\impeller.dll
.\scripts\fetch-impeller.ps1 -Vendor    # also refreshes vendor\impeller\
```

## Re-run the generator

After a pin change, refresh `vendor/impeller/` with the script, then:

```lisp
(asdf:load-system "cl-stack-impeller/generator")
(cl-stack-impeller.generator:write-bindings-file)   ; replaces src/bindings.lisp
```

Commit the header and `src/bindings.lisp` together. A test fails when the
committed file is not the generator's output. The generator needs no compiler and
no network. It joins continued lines before it drops comments, as C does, and
reads both branches of every `#if`. Prototypes with `...` or a
`va_list` are left out (1.4.0 has none). Any other declaration it does not know is
an error, and then nothing is written: an unknown type, a struct by value, a name
declared twice.

## Tests

```powershell
cl-repo.cmd test
```

The GL, frame and Vulkan tests open a hidden SDL window, so they need a desktop
session and a driver with an OpenGL ES profile and Vulkan. They are never skipped.
`cl-stack-impeller/headless-tests` is the part without a window; CI runs it on Windows.
The handle tests read a font file of the platform.
