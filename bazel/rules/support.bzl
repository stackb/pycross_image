"""
Support functions
"""

load("@aspect_bazel_lib//lib:transitions.bzl", "platform_transition_binary")
load("@rules_pkg//pkg:tar.bzl", "pkg_tar")
load("@rules_pkg//pkg:mappings.bzl", "pkg_files")

# load("@aspect_bazel_lib//lib:paths.bzl", "to_rlocation_path")

defaults = struct(
    python_config_setting = "@python//:x86_64-unknown-linux-gnu",
    target_platform = "@pycross_image//bazel/platforms:linux_x86_64",
    cross_name_prefix = "x",
    image_tag = "latest",
)

# def _runfile_path(ctx, file, runfiles_dir):
#     return paths.join(runfiles_dir, to_rlocation_path(ctx, file))

# def _runfiles_dir(root, default_info):
#     manifest = default_info.files_to_run.runfiles_manifest

#     nobuild_runfile_links_is_set = manifest.short_path.endswith("_manifest")

#     if nobuild_runfile_links_is_set:
#         # When `--nobuild_runfile_links` is set, runfiles_manifest points to the manifest
#         # file sitting adjacent to the runfiles tree rather than within it.
#         runfiles = default_info.files_to_run.runfiles_manifest.short_path.replace("_manifest", "")
#     else:
#         runfiles = manifest.short_path.replace(manifest.basename, "")[:-1]

#     return paths.join(root, runfiles.replace(".sh", ""))

def _is_external_file(file):
    return file.short_path.startswith("../")

def _is_interpreter_file(file):
    return "x86_64-unknown-linux-gnu/" in file.short_path

def _py_filegroups_impl(ctx):
    default_info = ctx.attr.binary[DefaultInfo]
    # runfiles_dir = _runfiles_dir(ctx.attr.root, default_info)

    all_files = depset(transitive = [
        default_info.files,
        default_info.default_runfiles.files,
    ])

    interpreter_files = []
    external_files = []
    app_files = []

    for file in all_files.to_list():
        # print("file:", file.root, file.short_path)
        if _is_interpreter_file(file):
            interpreter_files.append(file)
        elif _is_external_file(file):
            external_files.append(file)
        else:
            # print("app_file: ", file)
            app_files.append(file)

    return [
        DefaultInfo(files = all_files),
        OutputGroupInfo(
            app = depset(app_files),
            interpreter = depset(interpreter_files),
            external = depset(external_files),
        ),
    ]

_py_filegroups = rule(
    implementation = _py_filegroups_impl,
    attrs = {
        "binary": attr.label(
            doc = "label to the py_binary (or any DefaultInfo provider)",
            mandatory = True,
        ),
    },
)

def py_layers(name, binary):
    """Create three layers for a py_binary target: interpreter, third-party dependencies, and application code.

    based on: https://github.com/aspect-build/bazel-examples/blob/a25b6c0ba307545aff6c4b5feb4ae875d7d507f1/oci_python_image/py_layer.bzl

    This allows a container image to have smaller uploads, since the application layer usually changes more
    than the other two.

    Args:
        name: prefix for generated targets, to ensure they are unique within the package
        binary: a py_binary target
    Returns:
        a list of labels for the layers, which are tar files
    """

    _py_filegroups(
        name = name + "_files",
        binary = binary,
    )

    result = []
    for output_group in ["interpreter", "external", "app"]:
        filegroup_target = "{}.{}_filegroup".format(name, output_group)
        pkg_files_target = "{}.{}_pkg_files".format(name, output_group)
        tar_target = "{}.{}_tar".format(name, output_group)
        result.append(tar_target)

        native.filegroup(
            name = filegroup_target,
            srcs = [name + "_files"],
            output_group = output_group,
        )
        pkg_files(
            name = pkg_files_target,
            srcs = [filegroup_target],
            prefix = native.package_name() if output_group == "app" else "usr",
            # strip_prefix = strip_prefix.from_pkg(),
            strip_prefix = "",
        )
        pkg_tar(
            name = tar_target,
            srcs = [pkg_files_target],
        )

    return result

def _make_entrypoint(toolchain_config_setting_label, workdir, cmd):
    label = Label(toolchain_config_setting_label)
    return "{workdir}/{cmd}.runfiles/{python_toolchains_workspace_name}_{python_toolchains_config_setting}/bin/python3".format(
        workdir = workdir,
        cmd = cmd,
        python_toolchains_workspace_name = label.workspace_name,
        python_toolchains_config_setting = label.name,
    )

def pycross_binary(
        binary,
        name = None,
        cross_name_prefix = defaults.cross_name_prefix,
        python_config_setting = defaults.python_config_setting,
        target_platform = defaults.target_platform,
        image_tag = defaults.image_tag,
        repo_tag = None):
    """pycross_binary declares a transitioned py_binary and prepares the image metadata.

    Args:
        name: name of the cross_binary, will be
        binary: a Label to a py_binary to be packaged
        cross_name_prefix: a prefix that can be used to make the platform_transition_binary name more unique.
        python_config_setting: optional label to the python interpreter config_setting rule.
        target_platform: Label string: the platform to transition to
        image_tag: a tag for the image, defaults to "latest"
        repo_tag: repo_tag for the image, defaults to '{package_name}/{label_name}/{tag}'
    Returns:
        a struct for the image metadata.
    """

    # Label: the label of the py_binary to be packaged
    target = native.package_relative_label(binary)

    # string: a label name for the platform_transition_binary. use a prefix such
    # that if a package has both an oci and docker py_image, the
    # platform_transition_binary names don't collide.
    name = cross_name_prefix + target.name

    # string: the workdir.  The entrypoint will be in the directory where the
    # platform_transition_binary lives
    workdir = "/"

    # string: the (repo_)tag of the container.  Can be overridden by user.
    if not repo_tag:
        repo_tag = "%s/%s:%s" % (target.package, target.name, image_tag)

    # string: the entrypoint. See structure test for details.
    entrypoint = _make_entrypoint(python_config_setting, workdir, target.name)

    platform_transition_binary(
        name = name,
        binary = binary,
        target_platform = target_platform,
    )

    return struct(
        cross_binary_name = name,
        workdir = workdir,
        entrypoint = [entrypoint],
        cmd = [target.name],
        repo_tag = repo_tag,
    )
