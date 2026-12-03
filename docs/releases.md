# Release ownership

The four specialists are versioned Python wheels. Their main workflows publish the verified wheel and SHA256SUMS as GitHub Release assets. The supervisor pins the selected distributions. Wheel changes require a package version bump.

The API, web, supervisor and inference repositories build and smoke-test OCI images. After a successful build on main, each repository pushes its tested image to GHCR and emits image-reference.json with the image digest and full source commit. The Azure rollout belongs to this Terraform repository.

Download an image-reference artifact from the successful main run. Validate it before including it in a reviewed environment manifest:

```sh
python3 scripts/validate_image_reference.py web image-reference.json
```

Record the four selected digests and their source commits alongside the model revision and supervisor wheel pins. RS-11 defines the environment and workload identities. RS-12 promotes a reviewed release manifest, installs the gateway and model, and retains the preceding manifest for rollback.
