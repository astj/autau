# Third-party notices

autau itself is MIT licensed (see [LICENSE](LICENSE)). It includes, or is derived from, the works below.

## OpenUtau

<https://github.com/openutau/OpenUtau>, commit `edd6c4a`

`Sources/AutauCore` contains Swift ports of parts of `OpenUtau.Core`, including the Classic worldline resampler.

```
The MIT License (MIT)

Copyright (c) 2014 StAkira

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## worldline-kit

<https://github.com/astj/worldline-kit>: the synthesis engine of OpenUtau (MIT) with WORLD, libpyin and libgvps (BSD),
and the stretching and cross-fading of its WORLDLINE renderers, ported to C++.
Fetched by Swift Package Manager; not in this repository. Its `THIRD_PARTY_NOTICES.md` has their license texts;
`tools/build-component.sh` puts it into the component.

## ou-classic-kit

<https://github.com/astj/ou-classic-kit>: the wavtools of OpenUtau's CLASSIC renderer (MIT) and its resampler Hifisampler
(Apache License 2.0, in `Sources/COuHifisampler`), with parts of other works. Fetched by Swift Package Manager; not in this
repository. Its `THIRD_PARTY_NOTICES.md` has their license texts; `tools/build-component.sh` puts it into the component.
The plugin and the app only have Hifisampler inside when they are built with the vocoder below.

## ONNX Runtime

<https://github.com/microsoft/onnxruntime>, version 1.23.2

`Sources/COnnxRuntime/onnxruntime` has two headers of its C API. The library itself, and the network it runs for
WORLDLINE-R1.1 and Hifisampler, are not in this repository; `tools/fetch-hnsep.sh` fetches them together with their license
texts, and `tools/run-ipad-app.sh` and `tools/build-component.sh` put all of that into the app and the component.

```
MIT License

Copyright (c) Microsoft Corporation

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## The vocoder of Hifisampler

The vocoder it runs is not in this repository; `tools/fetch-hifisampler.sh` fetches it. It is by the
[OpenVPI Team](https://github.com/openvpi/vocoders), under
[CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/): **what contains it must not be used commercially**, and
has to come with its `NOTICE-vocoder.txt`. `tools/run-ipad-app.sh` and `tools/build-component.sh` put both into the app and the
component when the vocoder was fetched, unless `AUTAU_HIFI=no` is set.

## Yams

<https://github.com/jpsim/Yams> (MIT), which includes LibYAML (MIT). Fetched by Swift Package Manager; not in this repository.
A binary that is given to others has to come with their license texts.
