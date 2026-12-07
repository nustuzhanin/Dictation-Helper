# Offline parity fixtures

`en_test.wav` and `ru_test.wav` are from `vanch007/mlx-gigaam` revision
`9ec63aa9f06b3228aac4fc4a1ab75a9e4cbddb41` (MIT; see THIRD_PARTY_NOTICES.md).

`numerical-reference.safetensors` contains the first 5,280 samples of `en_test.wav`
and their reference log-mel features, causal frontend output and first 320 ms
streaming encoder output. Generated with the upstream runtime, the pinned model
snapshot, fp16 encoder / Q8 linear weights, group size 64, and 32-frame left context.

These files are test resources only, not app resources. No Python runtime is
needed to execute the tests. Numeric tolerances allow minor fp16 backend differences;
the Russian and English transcript comparisons are exact.
