# Smithay, with corrections

This is [Smithay](https://github.com/Smithay/smithay) 0.7.0 (MIT licence, see
`smithay/LICENSE.txt`) as published on crates.io, without its examples and
benchmarks. `smithay.patch` holds every change we made. All of them keep an app
that sends nonsense from ending the session; `tests/fuzz.py` found most.

To move to a newer version, unpack it here, apply the patch, and run the fuzzer.
