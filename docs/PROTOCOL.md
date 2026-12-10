# Implemented protocol boundary

This document describes the code in this repository, not a complete normative CarLife specification and not verified Samsung S26 Ultra behavior.

## Connection role

In the supported transport model the phone listens on TCP ports. `TCPChannelClient` first connects CMD 7240, then connects the other selected ports to the same selected IPv4 candidate. This command-first policy improves diagnosis. Default required channels are CMD 7240, VIDEO 8240, MEDIA 9240, TTS 9241, VR 9242, TOUCH 9340. Enabling DATA requires 9440 as well. If one required connection fails, the whole TCP attempt is cleaned up. Each connection stage has its own 12-second deadline. Initial refusal is reported immediately; the foreground automatic coordinator can retry after backoff. Local permission denial and explicit protocol rejection pause the affected candidate until user intervention.

The optional UDP 7999 listener accepts the observed `CarlifeHost` or CarWithin one-byte `01` beacon and presents its sender address as a candidate. It does not treat a UDP packet as authentication and does not guess mDNS services, probe an entire subnet or implement automotive Bluetooth/Wi-Fi Direct bootstrap. A manual IP does not start the phone's CarLife service.

Manual discovery has a 20-second window. Automatic foreground discovery uses a continuous listener with bounded counters and peers, independent of the TCP session generation, and stops when streaming, paused or backgrounded. Repeated start requests while active do not restart the listener. Local interface enumeration reads the iPad's addresses and netmasks; the public Wi-Fi path gateway API supplies a separate hotspot candidate. Neither starts the phone service. See [automatic connection](AUTOMATIC_CONNECTION.md) for the bounded candidate/retry policy.

## Framing

| Channel | Big-endian header |
| --- | --- |
| CMD / TOUCH | payload length `u16`, reserved `u16 = 0`, message ID `u32` |
| VIDEO / MEDIA / TTS / VR / DATA | payload length `u32`, timestamp `u32`, message ID `u32` |

Header length is excluded from payload length. TCP does not preserve message boundaries. Each channel has one incremental parser. This native TCP format does not include the outer USB AOA multiplexing header.

## Legacy session

The implemented path uses the publicly documented legacy version **1.0**:

1. HU `0x18001`, protocol version 1.0.
2. MD `0x10002`, require a positive match status.
3. HU `0x18027`, statistics; MD `0x10004`, device information.
4. HU `0x18003`, truthful development device information; HU `0x18007`, requested video parameters.
5. MD `0x10008`, actual agreed video parameters; HU `0x18009`, start.
6. MD VIDEO `0x20001`, complete Annex B access unit. Only decoded output is presented as an active display by the app.

`0x1000F` is a request to initialize video again, not the encoder ACK. Heartbeats use VIDEO `0x20002`. Encoder reset `0x1800B` triggers reinitialization and another ACK requirement. Timeouts bound every initial handshake stage. Version rejection and unsupported challenge/encryption requests stop with diagnostics; there is no invented successful authentication.

The app now selects the explicit `.samsung` profile, validated against Samsung CarLife 8.6.6: after phone information, send HU information, require a present and true boolean authentication result (0x1004B), acknowledge with 0x1804C, answer feature request 0x10051, then wait for the observed empty 0x10022 before initializing video. False/missing authentication results fail. The statistics channel is the locally selected numeric development label 29990001; this satisfies the observed format check but makes no manufacturer-authorization claim. See [Samsung handshake](SAMSUNG_HANDSHAKE.md).

MEDIA, TTS and VR sockets are parsed and drained. The app does not activate `AVAudioSession`, render PCM, record microphone audio, implement phone calls or force Bluetooth routing.

## Video and input

The decoder currently expects one complete video access unit per protocol video message. Within that access unit it accepts multiple NALs and both Annex B start-code lengths, retains the active SPS/PPS pair, waits for IDR and converts to AVCC. Multiple active SPS/PPS IDs and access units split across separate CarLife messages are not yet supported; a source requiring them needs a verified assembler change.

VideoToolbox output is displayed as image-backed CMSampleBuffers. Decoded images may be coalesced; compressed reference frames are not discarded without marking a discontinuity and requesting recovery.

The touch coordinate space is the MD encoder ACK's logical width/height. Aspect-fit black bars are excluded using the actual displayed image dimensions. Touch actions are down 0, up 1, move 2 and cancel 3. Home and Back are CarLife codes 1 and 14, not Android keycodes. Multitouch is not advertised.

## Diagnostics

Logs include state transitions, message IDs and lengths, requested and actual dimensions, transport errors and decoder recovery. Raw auth payloads, audio and video are not logged. Exported logs include the user-entered local IP. Review them before sharing.
