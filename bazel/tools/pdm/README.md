# pdm

PDM is used to manage python dependencies.

To sync the `pdm.lock` file:

    bazel run //bazel/tools/pdm -- sync

To lock it:

    bazel run //bazel/tools/pdm -- lock --static-urls

To run a PDM command for a different `pyproject.toml`:

    PDM_PROJECT=$(PWD)/example/oci bazel run //bazel/tools/pdm -- add grpclib
