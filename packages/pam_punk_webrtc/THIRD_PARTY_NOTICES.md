# Third-party notices

## Pion

The Dart transport and tests adapt portions of the following Pion projects. Each link points to the license at the pinned revision.

- [pion/datachannel v1.6.4](https://github.com/pion/datachannel/blob/2562c643973d3ebc4762e5b5467bca7071f39aaf/LICENSE) and [pion/sctp v1.12.3](https://github.com/pion/sctp/blob/4e38171763d953acec55808fb0e52da7bc479ce1/LICENSE) for DataChannel framing and SCTP.
- [pion/dtls v3.1.16](https://github.com/pion/dtls/blob/83eed8638b5bd09fb566dd7c7b6c81fe06410713/LICENSE) for the DTLS transport.
- [pion/ice v4.4.10](https://github.com/pion/ice/blob/8d07d4a52c623e7edc04f697d274bc113588ead3/LICENSE) and [pion/stun v4.0.1](https://github.com/pion/stun/blob/45d610324d90b26e95024a7febcaa86fdc7f83d7/LICENSE) for candidate gathering, connectivity checks and STUN messages.
- [pion/turn v5.1.4](https://github.com/pion/turn/blob/bc5cb6ceb399661dbaab95867ce290cc309386b2/LICENSE) for the UDP relay client.
- [pion/sdp v3.0.20](https://github.com/pion/sdp/blob/8921edc83d51945017b2e1a987733a23bb9a9004/LICENSE) for SDP parsing, serialization, JSEP, header extension mappings, codec metadata and test cases.

The reference harness also uses [pion/webrtc v4.2.30](https://github.com/pion/webrtc/blob/f96e3a1e0146d3eaee1cf54385b1cb97e38e088f/LICENSE) as an interoperability reference. All eight revisions carry the same notice. The [port inventory](https://github.com/dealnotedev/pam_punk_studio/blob/master/packages/pam_punk_webrtc/PORTING.md) maps the upstream files to their Dart counterparts.

```text
MIT License

Copyright (c) 2026 The Pion community <https://pion.ly>

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
```

## PineNaCl

The DTLS implementation uses [pinenacl 0.6.0](https://pub.dev/packages/pinenacl/versions/0.6.0) for X25519 and Ed25519.

```text
MIT License

Copyright (c) 2018 Pal Dorogi <pal.dorogi@gmail.com>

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
