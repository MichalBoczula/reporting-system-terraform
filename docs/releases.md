# Release ownership

The four specialists are versioned Python wheels. Their main workflows publish the verified wheel and SHA256SUMS as GitHub Release assets. The supervisor pins the selected distributions. Wheel changes require a package version bump.

The API, web, supervisor and inference repositories build and smoke-test OCI images. After a successful build on main, each repository pushes its tested image to GHCR and emits image-reference.json with the image digest and full source commit. The Azure rollout belongs to this Terraform repository.

Download an image-reference artifact from the successful main run. Validate it before including it in a reviewed environment manifest:

```sh
python3 scripts/validate_image_reference.py web image-reference.json
```

Record the four selected digests and their source commits. When the inference model and worker are implemented, include the model revision and pinned specialist versions. Promote reviewed manifests and retain the previous manifest for rollback. DEV provisioning and automated deployment are tracked in RS-11 and RS-12. Baseline Python images presently validate package installation.
