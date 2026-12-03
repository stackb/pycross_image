# Copyright 2017 The Bazel Authors. All rights reserved.
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#    http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
"""Rule for building a Container layer."""

load("@bazel_skylib//lib:dicts.bzl", "dicts")

# load(
#     "//container:layer_tools.bzl",
#     _layer_tools = "tools",
# )
load(
    ":filetype.bzl",
    deb_filetype = "deb",
    tar_filetype = "tar",
)
load(
    ":path.bzl",
    "dirname",
    "strip_prefix",
    _canonicalize_path = "canonicalize",
    _join_path = "join",
)

_DEFAULT_MTIME = -1

def _magic_path(ctx, f, output_layer):
    # Right now the logic this uses is a bit crazy/buggy, so to support
    # bug-for-bug compatibility in the foo_image rules, expose the logic.
    # See also: https://github.com/bazelbuild/rules_docker/issues/106
    # See also: https://groups.google.com/forum/#!topic/bazel-discuss/1lX3aiTZX3Y

    if ctx.attr.data_path:
        # If data_prefix is specified, then add files relative to that.
        data_path = _join_path(
            dirname(output_layer.short_path),
            _canonicalize_path(ctx.attr.data_path),
        )

        # data path get get calculated incorrectly for external repo
        if data_path.startswith("/.."):
            data_path = data_path[1:]
        return strip_prefix(f.short_path, data_path)
    else:
        # Otherwise, files are added without a directory prefix at all.
        return f.basename

def build_layer(
        ctx,
        name,
        output_layer,
        files = None,
        file_map = None,
        empty_files = None,
        empty_dirs = None,
        directory = None,
        symlinks = None,
        debs = None,
        tars = None,
        operating_system = None):
    """Build the current layer for appending it to the base layer

    Args:
       ctx: The context
       name: The name of the layer
       output_layer: The output location for this layer
       files: Files to include in the layer
       file_map: Map of files to include in layer (source to dest inside layer)
       empty_files: List of empty files in the layer
       empty_dirs: List of empty dirs in the layer
       directory: Directory in which to store the file inside the layer
       symlinks: List of symlinks to include in the layer
       debs: List of debian package tar files
       tars: List of tar files
       operating_system: The OS (e.g., 'linux', 'windows')

    Returns:
       the layer tar and its sha256 digest

    """

    # toolchain_info = ctx.toolchains["@io_bazel_rules_docker//toolchains/docker:toolchain_type"].info
    # layer = output_layer
    # if toolchain_info.build_tar_target:
    #     build_layer_exec = toolchain_info.build_tar_target.files_to_run.executable
    # else:
    build_layer_exec = ctx.executable.build_layer
    args = ctx.actions.args()
    args.add(output_layer, format = "--output=%s")
    args.add(directory, format = "--directory=%s")
    args.add(ctx.attr.mode, format = "--mode=%s")

    if ctx.attr.mtime != _DEFAULT_MTIME:  # Note: Must match default in rule def.
        if ctx.attr.portable_mtime:
            fail("You may not set both mtime and portable_mtime")
        args.add(ctx.attr.mtime, format = "--mtime=%s")
    if ctx.attr.portable_mtime:
        args.add("--mtime=portable")
    if ctx.attr.enable_mtime_preservation:
        args.add("--enable_mtime_preservation=true")

    # xz_path = toolchain_info.xz_path
    # xz_tools = []
    # xz_input_manifests = []
    # if toolchain_info.xz_target:
    #     xz_path = toolchain_info.xz_target.files_to_run.executable.path
    #     xz_tools, _, xz_input_manifests = ctx.resolve_command(tools = [toolchain_info.xz_target])
    # elif toolchain_info.xz_path == "":
    #     print("WARNING: xz could not be found. Make sure it is in the path or set it " +
    #           "explicitly in the docker_toolchain_configure")
    # args.add(xz_path, format = "--xz_path=%s")

    # Windows layer.tar require two separate root directories instead of just 1
    # 'Files' is the equivalent of '.' in Linux images.
    # 'Hives' is unique to Windows Docker images.  It is where per layer registry
    # changes are stored.  rules_docker doesn't support registry deltas, but the
    # directory is required for compatibility on Windows.
    empty_root_dirs = []
    if (operating_system == "windows"):
        args.add("--root_directory=Files")
        empty_root_dirs = ["Files", "Hives"]
    elif build_layer_exec.path.endswith(".exe"):
        # Building on Windows, but not for Windows. Do not use the default root directory.
        args.add("--root_directory=")
        args.add("--force_posixpath=true")

    all_files = [struct(src = f.path, dst = _magic_path(ctx, f, output_layer)) for f in files]
    all_files += [struct(src = f.path, dst = path) for (path, f) in file_map.items()]
    manifest = struct(
        files = all_files,
        symlinks = [struct(linkname = k, target = symlinks[k]) for k in symlinks],
        empty_files = empty_files or [],
        empty_dirs = empty_dirs or [],
        empty_root_dirs = empty_root_dirs,
        tars = [f.path for f in tars],
        debs = [f.path for f in debs],
    )
    manifest_file = ctx.actions.declare_file(name + "-layer.manifest")
    ctx.actions.write(manifest_file, manifest.to_json())
    args.add(manifest_file, format = "--manifest=%s")

    ctx.actions.run(
        executable = build_layer_exec,
        arguments = [args],
        # input_manifests = xz_input_manifests,
        # tools = files + file_map.values() + tars + debs + [manifest_file] + xz_tools,
        tools = files + file_map.values() + tars + debs + [manifest_file],
        outputs = [output_layer],
        use_default_shell_env = True,
        mnemonic = "Tar",
    )
    return output_layer

def _collect_files(files, srcs):
    depsets = []
    for src in srcs:
        depsets.append(src[DefaultInfo].files)
        depsets.append(src[DefaultInfo].default_runfiles.files)

    # runfiles = runfiles.merge_all([src[DefaultInfo].default_runfiles for src in srcs])
    # return [DefaultInfo(
    #     files = ,
    #     runfiles = runfiles,
    # )]
    return depset(direct = files, transitive = depsets).to_list()
    # return files

def _impl(ctx):
    """Implementation for the container_layer rule.

  Args:
    ctx: The bazel rule context
  """
    name = ctx.label.name
    file_map = {}
    files = ctx.files.files
    empty_files = ctx.attr.empty_files
    empty_dirs = ctx.attr.empty_dirs
    directory = ctx.attr.directory
    symlinks = ctx.attr.symlinks
    operating_system = ctx.attr.operating_system
    compression = ctx.attr.compression
    compression_options = ctx.attr.compression_options
    debs = ctx.files.debs
    tars = ctx.files.tars
    output_layer = ctx.outputs.layer

    all_files = _collect_files(files, ctx.attr.files)

    # Generate the unzipped filesystem layer, and its sha256 (aka diff_id)
    layer = build_layer(
        ctx,
        name = name,
        output_layer = output_layer,
        files = all_files,
        file_map = file_map,
        empty_files = empty_files,
        empty_dirs = empty_dirs,
        directory = directory,
        symlinks = symlinks,
        debs = debs,
        tars = tars,
        operating_system = operating_system,
    )
    return DefaultInfo(
        files = depset([layer]),
    )

_layer_attrs = dicts.add({
    "build_layer": attr.label(
        default = Label("//bazel/tools/build_tar"),
        cfg = "exec",
        executable = True,
        allow_files = True,
    ),
    "compression": attr.string(default = "gzip"),
    "compression_options": attr.string_list(),
    "data_path": attr.string(
        doc = """Root path of the files.

        The directory structure from the files is preserved inside the
        Docker image, but a prefix path determined by `data_path`
        is removed from the directory structure. This path can
        be absolute from the workspace root if starting with a `/` or
        relative to the rule's directory. A relative path may starts with "./"
        (or be ".") but cannot use go up with "..". By default, the
        `data_path` attribute is unused, and all files should have no prefix.
        """,
    ),
    "debs": attr.label_list(
        allow_files = deb_filetype,
        doc = """Debian packages to extract.

        Deprecated: A list of debian packages that will be extracted in the Docker image.
        Note that this doesn't actually install the packages. Installation needs apt
        or apt-get which need to be executed within a running container which
        `container_image` can't do.""",
    ),
    "directory": attr.string(
        default = "/",
        doc = """Target directory.

        The directory in which to expand the specified files, defaulting to '/'.
        Only makes sense accompanying one of files/tars/debs.""",
    ),
    "empty_dirs": attr.string_list(),
    # Implicit/Undocumented dependencies.
    "empty_files": attr.string_list(),
    "enable_mtime_preservation": attr.bool(default = False),
    "files": attr.label_list(
        allow_files = True,
        doc = """File to add to the layer.

        A list of files that should be included in the layer.""",
    ),
    "mode": attr.string(
        default = "0o555",  # 0o555 == a+rx
        doc = "Set the mode of files added by the `files` attribute.",
    ),
    "mtime": attr.int(default = _DEFAULT_MTIME),
    "operating_system": attr.string(
        default = "linux",
    ),
    "portable_mtime": attr.bool(default = False),
    "symlinks": attr.string_dict(
        doc = """Symlinks to create in the layer.

        For example,

            symlinks = {
                "/path/to/link": "/path/to/target",
                ...
            },
        """,
    ),
    "tars": attr.label_list(
        allow_files = tar_filetype,
        doc = """Tar file to extract in the layer.

        A list of tar files whose content should be in the layer.""",
    ),
})

_layer_outputs = {
    "layer": "%{name}-layer.tar",
}

layer_struct = struct(
    attrs = _layer_attrs,
    outputs = _layer_outputs,
    implementation = _impl,
)

layer_rule = rule(
    implementation = layer_struct.implementation,
    attrs = layer_struct.attrs,
    outputs = layer_struct.outputs,
)
