# bits-recipe-tools

Shell include files that take the boilerplate out of [bits](https://github.com/bitsorg/bits)
recipes. A recipe sources one of them, gets a complete build for its build system
(CMake, autotools, Meson, pip, …) and overrides only the steps that differ.

```yaml
package: mylib
version: "1.2.0"
source: https://github.com/example/mylib
tag: "v%(version)s"
requires:
  - zlib
build_requires:
  - CMake
  - bits-recipe-tools
---
. $(bits-include CMakeRecipe)
MODULE_OPTIONS="--bin --lib --cmake"

function Configure() {
  cmake -S "$BITS_CMAKE_SRC" -B "$BITS_CMAKE_BUILD" \
    -DCMAKE_INSTALL_PREFIX="$INSTALLROOT" \
    -DCMAKE_BUILD_TYPE=Release \
    ${CMAKE_PREFIX_PATH:+-DCMAKE_PREFIX_PATH="${CMAKE_PREFIX_PATH}"} \
    -DMYLIB_TESTS=OFF
}
```

Three things make this work:

1. `bits-recipe-tools` is in the recipe's `build_requires`.
2. `. $(bits-include NAME)` sources the include file `NAME`.
3. Anything defined **after** that line replaces the default: a function for a step,
   `MODULE_OPTIONS` for the modulefile.

## The steps

Each include file defines `Run()`, which bits calls, and `Run()` calls these
functions in order. A recipe overrides any of them by defining a function of the same
name.

| Step | Default in `BitsRecipe` (the common base) |
|---|---|
| `Prepare` | Copy the source into a private build directory (`rsync` from `$SOURCEDIR`). |
| `Configure` | Nothing; each build system sets its own. |
| `Make` | Nothing; each build system sets its own. |
| `UnitTest` | Nothing. See [Tests](#tests). |
| `MakeInstall` | Nothing; each build system sets its own. |
| `MakeModule` | Write the modulefile from `MODULE_OPTIONS`. |
| `PostInstall` | Nothing. The place for fixes after installation. |
| `Clean` | Remove libtool `*.la` files from `$INSTALLROOT/lib`. |

The build runs under `set -e`, and each step is run as a plain command, so the first
failing command inside a step stops the build. Do not chain a step's commands with
`&&` to "make sure": write them on separate lines.

Variables bits provides to every step include `$SOURCEDIR`, `$INSTALLROOT`,
`$BUILDDIR`, `$JOBS`, `$PKGNAME`, `$PKGVERSION` and `<DEPENDENCY>_ROOT` for each
dependency. They are described in the bits
[recipe format reference](https://github.com/bitsorg/bits/blob/main/docs/REFERENCE.md#17-recipe-format-reference).

## Include files for a build system

| Include | For | Configure | Make | MakeInstall |
|---|---|---|---|---|
| `CMakeRecipe` | CMake projects | `cmake -S "$BITS_CMAKE_SRC" -B "$BITS_CMAKE_BUILD"` with the install prefix, `lib` as library directory, `Release` and `CMAKE_PREFIX_PATH` | `cmake --build` | `cmake --install` |
| `AutoToolsRecipe` | autoconf/automake | `./autogen.sh` only if there is no `configure`, then `./configure --prefix="$INSTALLROOT"` | `make -j $JOBS` | `make install` |
| `MakeRecipe` | plain Makefiles | nothing | `make -j $JOBS` | `make install PREFIX="$INSTALLROOT"` |
| `MesonRecipe` | Meson | `meson setup _build --prefix="$INSTALLROOT" --libdir=lib` | `meson compile` | `meson install` |
| `PythonRecipe` | a Python package built from its source | nothing | nothing | `pip install --no-deps --no-build-isolation .` into `$INSTALLROOT` |
| `PythonPipRecipe` | a Python package taken from PyPI | nothing | nothing | `pip install <name>==<version>` into `$INSTALLROOT` |
| `BinaryRecipe` | pre-built binaries | — | — | copy the unpacked tree to `$INSTALLROOT` |
| `DataRecipe` | data files only | — | — | copy the source tree to `$INSTALLROOT` |
| `MetaRecipe` | a package that only groups others | — | — | only the modulefile is written |
| `HomebrewRecipe` | macOS: use an installed Homebrew formula as a package | — | — | link the formula's directories into `$INSTALLROOT` |

Notes per include file:

- **`CMakeRecipe`**
  - The source copy is in `src/` and the build in `build/` beside it. A recipe that
    overrides `Configure` must use `$BITS_CMAKE_SRC` and `$BITS_CMAKE_BUILD`, never
    `$SOURCEDIR`: see [Rules](#rules).
  - `CMAKE_OPTIONS` is passed to the build tool by `Make`.
  - `SetBuildEnv` runs before everything else. To add to it, call the base first:
    `function SetBuildEnv() { _SetBuildEnvBase; export PKG_CONFIG_PATH=…; }`.
  - `UnitTest` does nothing; `RunCTest` runs the upstream `ctest` suite, so a recipe
    that wants it defines `function UnitTest() { RunCTest; }`.
- **`MesonRecipe`**: `MESON_BUILDDIR` (default `_build`) and `MESON_EXTRA_OPTIONS`
  (extra flags for `meson setup`). A `Configure` of your own should call
  `_meson_fixenv` first.
- **`PythonRecipe`** and **`PythonPipRecipe`**
  - `Python` must be in the recipe's `requires`.
  - They set `PYTHON_EXE`, `PYTHON_MAJOR_MINOR` (e.g. `3.12`) and `SITE_PACKAGES`.
  - Dependencies are bits packages, not pip's: list them in `requires`.
  - `PostInstall` rewrites the first line of installed scripts to
    `#!/usr/bin/env python3`; keep that if you override it.
  - `PythonPipRecipe` needs no `source:`. The PyPI name is the package name; set
    `PYPI_NAME` when it differs. bits can ask for a build from source
    (`bits build --pip-build`).
- **`BinaryRecipe`** and **`DataRecipe`** drop the downloaded archive itself and
  bits' own marker files from what is copied.
- **`HomebrewRecipe`** does not run `brew install`; the recipe's
  `prefer_system_check` does. Set `HOMEBREW_FORMULA` when the formula name is not the
  package name in lower case. The comments at the top of the file show a full example.

## MODULE_OPTIONS: what the modulefile sets

Set it after the include line. The default is `--bin --lib`.

| Flag | Effect |
|---|---|
| `--bin` | Adds `bin` to `PATH`; also sets `<PACKAGE>_ROOT`. |
| `--lib` | Adds `lib` and `lib64` to `LD_LIBRARY_PATH` (`DYLD_LIBRARY_PATH` on macOS); also sets `<PACKAGE>_INCLUDE_DIR`. |
| `--inc` | Sets `<PACKAGE>_INCLUDE_DIR` to `include`. |
| `--root` | Sets `<PACKAGE>_ROOT`. |
| `--cmake` | Adds the package to `CMAKE_PREFIX_PATH`. |
| `--pkgconfig` | Adds `lib/pkgconfig` and `lib64/pkgconfig` to `PKG_CONFIG_PATH`. |
| `--python` | Adds `lib/pythonX.Y/site-packages` to `PYTHONPATH` (needs `PYTHON_MAJOR_MINOR`, as the Python includes set it). |
| `--pysite` | Adds `lib/python/site-packages` to `PYTHONPATH`. |
| `--pylib` | Adds `lib` to `PYTHONPATH`. |
| `--root-inc` | Adds `include` to `ROOT_INCLUDE_PATH`. |

`<PACKAGE>` is the package name in upper case with `-` turned into `_`. Path entries
are added only if the directory exists when the module is loaded. The modulefile also
loads the modules of the package's runtime dependencies.

## Helpers

Source these after the build-system include, when the recipe needs them.

| Include | Provides |
|---|---|
| `BitsPatch` | Edits of source files that say what they do: `bits_file_replace FILE OLD NEW`, `bits_strip_token FILE... TOKEN`, `bits_file_insert_after FILE RE LINE`, `bits_file_sub FILE RE REPL`. Each logs how many changes it made and is safe to run twice. |
| `BitsPython` | For build steps that import Python modules of dependencies: `bits_pythonpath_from_deps`, `bits_include_path_from_deps`, `bits_enable_cython`. |
| `BitsArch` | Values that depend on the CPU: `bits_arch_select X86_VALUE ARM_VALUE`, `bits_goarch` (`amd64` or `arm64`), `bits_triple` (e.g. `x86_64-linux-gnu`). |
| `BitsMacOS` | macOS workarounds that do nothing elsewhere: `bits_is_macos`, `bits_macos_relocatable_ldflags`, `bits_macos_undefined_ldflags`, `bits_patch_libtool_undefined`, `bits_swig_lib`, `bits_macos_make_dylib`. |
| `FortranRecipe` | For old Fortran generators, sourced after `AutoToolsRecipe`: a `g77` that runs the stack's Fortran compiler, and the macOS shared-library link fix. |
| `PreloadRecipe` | `cvmfs_preload EXECUTABLE [ARGS]`: records the files a program opens at start, so that CVMFS clients can fetch them in one go. |

The comment block at the top of each file is its full description.

## Rules

- **Never write into `$SOURCEDIR`.** It is shared between builds and may be mounted
  read-only. Build in the private copy `Prepare` makes. For CMake, use
  `-S "$BITS_CMAKE_SRC" -B "$BITS_CMAKE_BUILD"`.
  `lint-out-of-source.sh [recipe-dir …]` reports recipes that break this.
  [OUT-OF-SOURCE-MIGRATION.md](OUT-OF-SOURCE-MIGRATION.md) gives the background.
- **Define overrides after the include line.** The include resets `MODULE_OPTIONS`
  and defines the default steps; what comes before it is overwritten.
- **Install into `$INSTALLROOT`**, with libraries in `lib`.
- **Guard `$JOBS`**: `make ${JOBS:+-j $JOBS}`.

## Tests

A recipe's `UnitTest` does nothing unless the recipe defines its own. A recipe's own
`UnitTest` runs in every build, and its failure fails the build. When a build is started
with `bits build --run-tests`, bits sets `BITS_RUN_TESTS` for every package it builds (with
`--test-packages`, for those named only). `UnitTest` then runs with `BITS_TEST_RESULTS`
pointing at a directory for its results; its output goes to
`$WORK_DIR/TESTS/<package>/test.log`, and a failure is recorded, not fatal. `RunCTest`
(CMakeRecipe) then writes a JUnit file there.

The tests also get the `ROOT_INCLUDE_PATH` entries that the dependencies' modulefiles add
(`--root-inc`, or a recipe's own `prepend-path ROOT_INCLUDE_PATH $PKG_ROOT/<dir>`) and the
build environment lacks. They come after the build environment's own entries, so ROOT finds
the headers `bits enter` would give it.

## Changing bits-recipe-tools

Recipes get these files through the `bits-recipe-tools` package, whose recipe (in
[lcg.bits](https://github.com/bitsorg/lcg.bits), `recipes/bits-recipe-tools.sh`) names
a tag of this repository. A change here reaches builds only when a new tag is made and
that recipe's `version` is raised. Because nearly every package depends on this one,
that recipe uses `consumer_hash_as` so that a new version does not rebuild them all;
read its description in the bits
[recipe format reference](https://github.com/bitsorg/bits/blob/main/docs/REFERENCE.md#17-recipe-format-reference)
before changing it.

Every top-level file except `README*` and `LICENSE*` is installed (`bits-*` into
`bin/`), so a new include file needs no change to the recipe.

## License

GPL-3.0-or-later; see [LICENSE](LICENSE) and [COPYRIGHT](COPYRIGHT). The include files
carry no licence header of their own, because their text is part of package hashes.
