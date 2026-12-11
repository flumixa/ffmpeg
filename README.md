# FFmpeg Base

FFmpeg base image for [flumixa](https://github.com/flumixa).

[![alpine](https://github.com/flumixa/ffmpeg/actions/workflows/build_base_alpine.yaml/badge.svg)](https://github.com/flumixa/ffmpeg/actions/workflows/build_base_alpine.yaml)
[![alpine-rpi](https://github.com/flumixa/ffmpeg/actions/workflows/build_base_alpine-rpi.yaml/badge.svg)](https://github.com/flumixa/ffmpeg/actions/workflows/build_base_alpine-rpi.yaml)
[![ubuntu-ffmpeg-vvapi](https://github.com/flumixa/ffmpeg/actions/workflows/build_base_ubuntu-vaapi.yaml/badge.svg)](https://github.com/flumixa/ffmpeg/actions/workflows/build_base_ubuntu-vaapi.yaml)
[![ubuntu-cuda](https://github.com/flumixa/ffmpeg/actions/workflows/build_base_ubuntu-cuda.yaml/badge.svg)](https://github.com/flumixa/ffmpeg/actions/workflows/build_base_ubuntu-cuda.yaml)

Branch: 7.0

## Config:

```sh
--enable-libv4l2
--enable-libfreetype
--enable-libharfbuzz
--enable-alsa
--enable-libsrt
--enable-libx264
--enable-libx265
--enable-libvpx
--enable-libmp3lame
--enable-libopus
--enable-libvorbis
```

_Additional information can be found in the Dockerfiles._

## Patches ([contrib](contrib/)):

- JSON-Stats (expands progress data per file in json format)
- HLS Bitrate (calculates bitrate estimate for HLS master playlist)

## Images and Platforms:

| Dockerimage                                                         | OS           | Plattform                                | GPU                                         |
|---------------------------------------------------------------------|--------------|------------------------------------------|---------------------------------------------|
| docker.io/sharapov/flumixa-base:ffmpeg7.0.2-alpine3.20              | Alpine 3.20  | linux/amd64, linux/arm64, linux/arm/v7   | -                                           |
| docker.io/sharapov/flumixa-base:ffmpeg7.0.2-rpi-alpine3.20          | Alpine 3.20  | Raspberry Pi (linux/arm/v7, linux/arm64) | MMAL/OMX/V4L2-M2M (32bit), V4L2-M2M (64bit) |
| docker.io/sharapov/flumixa-base:ffmpeg7.0.2-cuda-ubuntu22.04-cuda11 | Ubuntu 22.04 | linux/amd64                              | Nvidia Cuda 11                              |
| docker.io/sharapov/flumixa-base:ffmpeg7.0.2-cuda-ubuntu24.04-cuda12 | Ubuntu 24.04 | linux/amd64                              | Nvidia Cuda 12                              |
| docker.io/sharapov/flumixa-base:ffmpeg7.0.2-vaapi-ubuntu24.04       | Ubuntu 24.04 | linux/amd64                              | Intel VAAPI                                 |

These tags are rewritten by every release of this branch. To pin a build, use its per-release tag,
which is never rewritten: the tag plus the release name, e.g. `ffmpeg7.0.2-alpine3.20-flumixa-1` for release
`v7.0.2-flumixa-1`. Add the digest (`tag@sha256:…`) to be fully safe. The `ffmpeg-*-latest` tags
are published from the 8.0 branch only.

More tags: https://hub.docker.com/repository/docker/sharapov/flumixa-base/general

## Build & test

```sh
$ git clone github.com/flumixa/ffmpeg
$ ./Build.sh {arg}
```

Args:

- default (alpine-ffmpeg-latest)
- rpi (alpine-ffmpeg-rpi-latest)
- cuda (ubuntu-ffmpeg-cuda-latest)
- vaapi (ubuntu-ffmpeg-vaapi-latest)

### Releasing

Push a tag like `v7.0.2-flumixa-1` to rebuild all Docker images and publish them under the tags
above and the per-release tag. The tag must start with `v<ffmpeg version>-`, matching the version
the image workflows build, and its per-release image tags must not exist yet.

```sh
$ git tag v7.0.2-flumixa-1
$ git push origin v7.0.2-flumixa-1
```

Running an image workflow (`build_base_*.yaml`) by hand is a test build: it builds every platform
and publishes nothing.

## Known problems:

The libraries are currently not compiled due to errors caused by Docker virtualization.

## Feature requests:

Please create an issue with your use case and all the requirements.

## Licence

The images are distributed under the GNU General Public License version 3 or later
([LICENSE](LICENSE)): FFmpeg is configured with `--enable-gpl --enable-version3` and linked with
x264, x265 and other GPL libraries. Nonfree components (`--enable-nonfree`, libfdk-aac, CUDA nvcc,
libnpp) are not compiled in; `scripts/check-build.sh` fails any build that has them.

Every Docker image contains `COPYING.GPLv3` and `SOURCE.txt` under `/usr/share/licenses/ffmpeg/`.
`SOURCE.txt` says where to get the corresponding source: the FFmpeg version, the patches from
`contrib/` (applied in the order of `contrib/series`), the build commit and the third-party
libraries with their versions.
