# examples

```
example
├── BUILD.bazel
├── local.WORKSPACE
├── docker
│   ├── BUILD.in
│   ├── WORKSPACE.in
│   ├── pdm.lock
│   ├── pyproject.toml
│   ├── src
│   │   └── app
│   │       ├── BUILD.in
│   │       └── app.py
│   ├── step3.bzl
│   └── step4.bzl
└── oci
    ├── BUILD.in
    ├── WORKSPACE.in
    ├── pdm.lock
    ├── pyproject.toml
    ├── src
    │   └── app
    │       ├── BUILD.in
    │       └── app.py
    ├── step3.bzl
    └── step4.bzl
```

Given:

```bazel
example_test(
    name = "oci",
    srcs = [
        "oci/.bazelversion",
        "oci/BUILD.in",
        "oci/WORKSPACE.in",
        "oci/pdm.lock",
        "oci/pyproject.toml",
        "oci/src/app/BUILD.in",
        "oci/src/app/app.py",
        "oci/step3.bzl",
        "oci/step4.bzl",
    ],
    workspace_template = "local.WORKSPACE",
)
```

1. Files in an `example_test` are written to a `config.json` file and passed to
   the generator tool `//bazel/tools/example_test/generator`.
2. The generator tool reads all the source files and produces a single
   `example_{name}_test.go` file
    - test source file is consumed by a `go_bazel_test`. 
    - The `local.WORKSPACE` and `WORKSPACE.in` files are concatenated to an
      effective `WORKSPACE` file.
    - `BUILD.in` files are renamed to `BUILD.bazel`.
3. The `go_bazel_test` creates a synthetic test workspace and uses the
   bazel_testing library to invoke bazel in the synthetic workspace (e.g.
   `bazel_testing.RunBazel("build", "...")`).
