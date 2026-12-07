# GigaAMNative

Native, in-process GigaAM v4 streaming recognition for Apple Silicon. No Python,
subprocess, IPC, base64 PCM, or tokenizer binary dependency.

## Scope

- Pinned `vanch007/GigaAM-v4-MLX` snapshot; incompatible architectures fail preparation.
- Mono Float32 PCM at 16 kHz, matching `MLXRecordingSession`'s existing resampler.
- 64-bin log-mel features using the checkpoint's exact Hann window and filterbank.
- Stateful Zapformer: causal frontend, 320 ms chunks, 32-frame left context,
  interleaved RoPE, gated attention/convolutions and weighted context means.
- Q8 affine encoder linear layers (group size 64), fp16 remaining encoder weights,
  fp32 e2e RNN-T head, SentencePiece decoding in Swift.
- Only the e2e head is evaluated (the app never used the raw head).
- Per-stream caches and decoder state; append/finish return text deltas.
- All inference must run on the recording pipeline's serial background queue.

`GigaAMModelStore.prepare` downloads only config, e2e tokenizer, weights and license.
It reuses complete snapshots from `HF_HUB_CACHE`, `HF_HOME/hub`, or the default
`~/.cache/huggingface/hub`, then uses Application Support for new downloads.
Downloads use temporary files and verify pinned byte counts before replacing cache
entries. No audio is sent over the network; offline preparation works once cached.

## Checks

From this directory:

```bash
swift build
swift test
```

GPU inference needs MLX's compiled Metal shaders. Xcode builds these automatically
(install `xcodebuild -downloadComponent MetalToolchain` if needed). For the complete
test suite including GPU inference, use Xcode:

```bash
xcodebuild -scheme GigaAMNative -destination 'platform=macOS,arch=arm64' test
```

The integration tests skip unless `GIGAAM_TEST_MODEL` points to a local directory
containing the pinned weights, config and tokenizer. Set it in the test scheme,
or prefix it with `TEST_RUNNER_` when invoking `xcodebuild`:

```bash
TEST_RUNNER_GIGAAM_TEST_MODEL="$HOME/.cache/huggingface/hub/models--vanch007--GigaAM-v4-MLX/snapshots/2cd1375c1fe022f3f80eb3408b90b8d9405c7515" \
xcodebuild -scheme GigaAMNative -destination 'platform=macOS,arch=arm64' \
  -parallel-testing-enabled NO -collect-test-diagnostics never test
```

Audio fixtures and numerical references are bundled with the tests (not with the
app). Integration checks run offline and exercise exact Russian/English transcript
parity, intermediate tensors, different packet sizes, silence, repeated finalization,
cancellation, empty streams, and invalid samples. A separate cache check verifies
that a complete Hugging Face snapshot needs no download, including symlinked blobs.
No microphone or Accessibility permissions are required.

Signed installers are distributed through GitHub Releases; DMG files are not committed to the source repository.
