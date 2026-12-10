#!/usr/bin/env python3
"""Synthetic CarLife 1.0 phone for simulator/manual integration testing.

The CLI defaults to the observed Samsung message order, using synthetic replies.
This exercises the app's protocol path; it does not validate Samsung support or
implement a real phone's authorization checks. Use --legacy-direct for the older
direct video setup sequence.
No third-party Python packages, microphone, phone connection, or ADB required.
"""
from __future__ import annotations
import argparse
import asyncio
from pathlib import Path
import struct

PORTS = {1: 7240, 2: 8240, 3: 9240, 4: 9241, 5: 9242, 6: 9340, 7: 9440}
DEFAULT_FIXTURE = Path(__file__).resolve().parent.parent / "Tests/Fixtures/test-pattern.h264"


def varint(value: int) -> bytes:
    if value < 0:
        value &= (1 << 64) - 1
    output = bytearray()
    while value >= 128:
        output.append((value & 127) | 128)
        value >>= 7
    output.append(value)
    return bytes(output)


def integer(field: int, value: int) -> bytes:
    return varint(field << 3) + varint(value)


def string(field: int, value: str) -> bytes:
    encoded = value.encode("utf-8")
    return varint((field << 3) | 2) + varint(len(encoded)) + encoded


def fields(data: bytes) -> dict[int, int | bytes]:
    position = 0

    def read_varint():
        nonlocal position
        result = 0
        for shift in range(0, 70, 7):
            if position >= len(data):
                raise ValueError("truncated protobuf")
            value = data[position]
            position += 1
            result |= (value & 127) << shift
            if not value & 128:
                return result
        raise ValueError("oversized varint")

    output = {}
    while position < len(data):
        tag = read_varint()
        wire = tag & 7
        if tag >> 3 == 0:
            raise ValueError("zero field number")
        if wire == 0:
            output[tag >> 3] = read_varint()
        elif wire == 2:
            size = read_varint()
            if position + size > len(data):
                raise ValueError("truncated length-delimited field")
            output[tag >> 3] = data[position:position + size]
            position += size
        else:
            raise ValueError("mock accepts only varint and length-delimited fields")
    return output


def frame(channel: int, message_id: int, payload=b"", timestamp=0) -> bytes:
    if channel in (1, 6):
        return struct.pack(">HHI", len(payload), 0, message_id) + payload
    return struct.pack(">III", len(payload), timestamp & 0xffffffff, message_id) + payload


async def read_frame(reader: asyncio.StreamReader, channel: int):
    if channel in (1, 6):
        size, reserved, message_id = struct.unpack(">HHI", await reader.readexactly(8))
        if reserved:
            raise ValueError("nonzero reserved header")
        timestamp = 0
    else:
        size, timestamp, message_id = struct.unpack(">III", await reader.readexactly(12))
    if size > 8 * 1024 * 1024:
        raise ValueError("frame too large")
    return message_id, timestamp, await reader.readexactly(size)


def split_access_units(data: bytes) -> list[bytes]:
    """Fixture is generated with AUD=1. Split at AUDs, retaining SPS/PPS."""
    starts = []
    index = 0
    while index + 3 < len(data):
        prefix = 4 if data[index:index + 4] == b"\0\0\0\1" else 3 if data[index:index + 3] == b"\0\0\1" else 0
        if prefix:
            if index + prefix < len(data) and data[index + prefix] & 31 == 9:
                starts.append(index)
            index += prefix
        else:
            index += 1
    if not starts or starts[0] != 0:
        raise ValueError("fixture must begin with an H.264 AUD; regenerate with Tools/create_fixture.py")
    return [data[a:b] for a, b in zip(starts, starts[1:] + [len(data)])]


class MockPhone:
    def __init__(self, access_units: list[bytes], *, width=640, height=360, fps=15,
                 fragment=False, samsung=False):
        self.access_units = access_units
        self.width, self.height, self.fps = width, height, fps
        self.fragment = fragment
        # Keep direct construction compatible with the existing legacy fixtures.
        self.samsung = samsung
        self.handshake_stage = "version"
        self.links: dict[int, asyncio.StreamWriter] = {}
        self.stream_task = None
        self.heartbeat_task = None
        self.events = []
        self.generation = 0

    async def send(self, channel, message_id, payload=b"", timestamp=0):
        writer = self.links.get(channel)
        if writer is None or writer.is_closing():
            return
        data = frame(channel, message_id, payload, timestamp)
        # Deliberately split protocol headers across TCP writes.
        if self.fragment:
            writer.write(data[:3])
            await writer.drain()
            await asyncio.sleep(0.001)
            writer.write(data[3:7])
            await writer.drain()
            await asyncio.sleep(0.001)
            writer.write(data[7:])
        else:
            writer.write(data)
        await writer.drain()

    async def handle(self, channel, reader, writer):
        peer = writer.get_extra_info("peername")
        print(f"channel {channel} connected: {peer}", flush=True)
        if channel in self.links:
            self.close()
        run = self.generation
        self.links[channel] = writer
        try:
            while True:
                message_id, _, payload = await read_frame(reader, channel)
                if run != self.generation:
                    break
                self.events.append((channel, message_id, payload))
                if len(self.events) > 500:
                    self.events.pop(0)
                if channel == 1:
                    await self.command(message_id, payload)
                elif channel == 6:
                    print(f"touch/key 0x{message_id:x}: {fields(payload)}", flush=True)
        except (asyncio.IncompleteReadError, ConnectionError, ValueError) as error:
            print(f"channel {channel} ended: {type(error).__name__}", flush=True)
        finally:
            if self.links.get(channel) is writer:
                self.close()
            writer.close()
            try:
                await writer.wait_closed()
            except ConnectionError:
                pass

    async def command(self, message_id, payload):
        if message_id == 0x18001:
            version = fields(payload)
            status = 1 if version.get(1) == 1 and version.get(2) == 0 else 2
            if self.samsung:
                for task in (self.stream_task, self.heartbeat_task):
                    if task:
                        task.cancel()
                self.stream_task = self.heartbeat_task = None
                self.handshake_stage = "statistics" if status == 1 else "rejected"
            await self.send(1, 0x10002, integer(1, status) + integer(2, 1))
        elif message_id == 0x18027:
            if self.samsung:
                self.require_stage(message_id, "statistics")
                self.handshake_stage = "hu_info"
            await self.send(1, 0x10004, string(1, "MockOS") + string(4, "Synthetic") + string(14, "TestPhone"))
        elif self.samsung and message_id == 0x18003:
            self.require_stage(message_id, "hu_info")
            self.handshake_stage = "auth_ack"
            # Synthetic acceptance only; no credentials or certificate validation.
            await self.send(1, 0x1004b, integer(1, 1))
        elif self.samsung and message_id == 0x1804c:
            self.require_stage(message_id, "auth_ack")
            self.handshake_stage = "feature_response"
            await self.send(1, 0x10051)
        elif self.samsung and message_id == 0x18052:
            self.require_stage(message_id, "feature_response")
            self.handshake_stage = "video_init"
            await self.send(1, 0x10022)
        elif message_id == 0x18007:
            if self.samsung:
                self.require_stage(message_id, "video_init", "video_start", "streaming")
                self.handshake_stage = "video_start"
            # Deliberately acknowledge the fixture size rather than requested size.
            await self.send(1, 0x10008, integer(1, self.width) + integer(2, self.height) + integer(3, self.fps))
        elif message_id == 0x18009:
            if self.samsung:
                self.require_stage(message_id, "video_start", "streaming")
                self.handshake_stage = "streaming"
            if self.stream_task is None or self.stream_task.done():
                self.stream_task = asyncio.create_task(self.stream())
            if self.heartbeat_task is None or self.heartbeat_task.done():
                self.heartbeat_task = asyncio.create_task(self.heartbeat())
        elif message_id in (0x1800a, 0x1800b):
            if self.stream_task:
                self.stream_task.cancel()
                self.stream_task = None
            if self.samsung and self.handshake_stage == "streaming":
                self.handshake_stage = "video_start"

    def require_stage(self, message_id, *expected):
        if self.handshake_stage not in expected:
            print(f"unexpected command 0x{message_id:x} at Samsung stage "
                  f"{self.handshake_stage}; expected {', '.join(expected)}", flush=True)
            raise ValueError("out-of-order synthetic Samsung handshake")

    async def stream(self):
        number = 0
        try:
            while True:
                for payload in self.access_units:
                    await self.send(2, 0x20001, payload, number * 1000 // self.fps)
                    number += 1
                    await asyncio.sleep(1 / self.fps)
        except (ConnectionError, asyncio.CancelledError):
            pass

    async def heartbeat(self):
        try:
            while True:
                await asyncio.sleep(1)
                await self.send(2, 0x20002)
        except (ConnectionError, asyncio.CancelledError):
            pass

    def close(self):
        self.generation += 1
        self.handshake_stage = "version"
        for task in (self.stream_task, self.heartbeat_task):
            if task:
                task.cancel()
        self.stream_task = self.heartbeat_task = None
        for writer in self.links.values():
            writer.close()
        self.links.clear()


async def run(args):
    phone = MockPhone(split_access_units(args.fixture.read_bytes()),
                      fragment=args.fragment, samsung=not args.legacy_direct)
    servers = []
    try:
        for channel, port in PORTS.items():
            async def client(reader, writer, channel=channel):
                await phone.handle(channel, reader, writer)
            servers.append(await asyncio.start_server(client, args.host, port))
        print(f"Synthetic phone listening at {args.host}: {list(PORTS.values())}", flush=True)
        print(f"Handshake: {'legacy direct' if args.legacy_direct else 'synthetic Samsung sequence'}", flush=True)
        print("iPad simulator: connect to 127.0.0.1. Physical iPad: use this computer's LAN IPv4.", flush=True)
        print("Fixture: 640x360, 15 FPS. Ctrl+C stops. This is NOT a Samsung compatibility test.", flush=True)
        await asyncio.Future()
    finally:
        phone.close()
        for server in servers:
            server.close()
            await server.wait_closed()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", default="127.0.0.1", help="use 0.0.0.0 for a physical iPad on your LAN")
    parser.add_argument("--fixture", type=Path, default=DEFAULT_FIXTURE)
    parser.add_argument("--fragment", action="store_true", help="fragment protocol headers to exercise the parser")
    parser.add_argument("--legacy-direct", action="store_true",
                        help="use legacy direct video setup instead of the synthetic Samsung handshake")
    args = parser.parse_args()
    try:
        asyncio.run(run(args))
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
