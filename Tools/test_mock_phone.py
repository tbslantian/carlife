#!/usr/bin/env python3
import asyncio
import struct
import unittest
from mock_phone import DEFAULT_FIXTURE, MockPhone, fields, frame, integer, read_frame, split_access_units


class MockPhoneTests(unittest.IsolatedAsyncioTestCase):
    async def test_fragmented_real_tcp_handshake_video_and_input(self):
        phone = MockPhone(split_access_units(DEFAULT_FIXTURE.read_bytes()), fragment=True)
        servers, connections = [], {}
        try:
            for channel in range(1, 8):
                async def accept(reader, writer, channel=channel):
                    await phone.handle(channel, reader, writer)
                server = await asyncio.start_server(accept, "127.0.0.1", 0)
                servers.append(server)
                port = server.sockets[0].getsockname()[1]
                connections[channel] = await asyncio.open_connection("127.0.0.1", port)

            async def send(channel, message_id, payload=b""):
                writer = connections[channel][1]
                writer.write(frame(channel, message_id, payload))
                await writer.drain()

            async def read(channel):
                return await asyncio.wait_for(read_frame(connections[channel][0], channel), 3)

            await send(1, 0x18001, integer(1, 1) + integer(2, 0))
            message_id, _, payload = await read(1)
            self.assertEqual((message_id, fields(payload)[1]), (0x10002, 1))
            await send(1, 0x18027)
            self.assertEqual((await read(1))[0], 0x10004)
            await send(1, 0x18003)
            await send(1, 0x18007, integer(1, 1280) + integer(2, 720) + integer(3, 30))
            message_id, _, payload = await read(1)
            self.assertEqual(message_id, 0x10008)
            self.assertEqual(fields(payload), {1: 640, 2: 360, 3: 15})
            await send(1, 0x18009)
            message_id, _, payload = await read(2)
            self.assertEqual(message_id, 0x20001)
            self.assertEqual(payload, phone.access_units[0])
            touch = integer(1, 0) + integer(2, 100) + integer(3, 200)
            await send(6, 0x68001, touch)
            await send(6, 0x68008, integer(1, 14))
            for _ in range(50):
                if any(event[1] == 0x68008 for event in phone.events):
                    break
                await asyncio.sleep(0.01)
            self.assertIn((6, 0x68001, touch), phone.events)
            self.assertIn((6, 0x68008, integer(1, 14)), phone.events)
        finally:
            phone.close()
            for _, writer in connections.values():
                writer.close()
                try:
                    await writer.wait_closed()
                except ConnectionError:
                    pass
            for server in servers:
                server.close()
                await server.wait_closed()

    async def test_rejects_invalid_header_before_allocating_payload(self):
        reader = asyncio.StreamReader()
        reader.feed_data(struct.pack(">III", 0xffffffff, 0, 0x20001))
        with self.assertRaises(ValueError):
            await read_frame(reader, 2)

    def test_fixture_is_30_access_units(self):
        units = split_access_units(DEFAULT_FIXTURE.read_bytes())
        self.assertEqual(len(units), 30)
        self.assertTrue(all(unit.startswith(b"\0\0\0\1\x09") for unit in units))


if __name__ == "__main__":
    unittest.main()
