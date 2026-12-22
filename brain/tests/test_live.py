#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import unittest

from victoria_brain.smarthome.live import (
    HomeAssistantLiveClient,
    build_websocket_url,
    device_payload,
)


class TestHomeAssistantLive(unittest.TestCase):
    def test_build_websocket_url(self):
        self.assertEqual(
            build_websocket_url("http://localhost:8123"),
            "ws://localhost:8123/api/websocket",
        )
        self.assertEqual(
            build_websocket_url("https://ha.example/"),
            "wss://ha.example/api/websocket",
        )
        self.assertEqual(
            build_websocket_url("ha.local:8123"),
            "ws://ha.local:8123/api/websocket",
        )
        self.assertEqual(
            build_websocket_url("ws://ha.local:8123"),
            "ws://ha.local:8123/api/websocket",
        )
        self.assertEqual(build_websocket_url(""), "")

    def test_device_payload(self):
        payload = device_payload(
            "light.kitchen",
            "on",
            {"friendly_name": "Kitchen Light", "brightness": 80},
        )
        self.assertIsNotNone(payload)
        assert payload is not None
        self.assertEqual(payload["id"], "light.kitchen")
        self.assertEqual(payload["name"], "Kitchen Light")
        self.assertEqual(payload["device_type"], "light")
        self.assertEqual(payload["state"], "on")
        self.assertEqual(payload["attributes"]["brightness"], 80)

        self.assertIsNone(device_payload("automation.morning", "on", {}))
        self.assertIsNone(device_payload("", "on", {}))

    def test_state_event_dispatch(self):
        seen = []
        client = HomeAssistantLiveClient(
            "http://localhost:8123",
            "token",
            lambda entity_id, state, attributes: seen.append(
                (entity_id, state, attributes)
            ),
        )

        client._handle_event(
            {
                "event_type": "state_changed",
                "data": {
                    "entity_id": "sensor.temperature",
                    "new_state": {
                        "state": "24.5",
                        "attributes": {"unit_of_measurement": "°C"},
                    },
                },
            }
        )
        self.assertEqual(
            seen,
            [
                (
                    "sensor.temperature",
                    "24.5",
                    {"unit_of_measurement": "°C"},
                )
            ],
        )

        client._handle_event({"event_type": "call_service", "data": {}})
        self.assertEqual(len(seen), 1)


if __name__ == "__main__":
    unittest.main()
