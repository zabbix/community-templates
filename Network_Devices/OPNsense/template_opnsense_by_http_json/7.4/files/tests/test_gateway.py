import json
import unittest
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[2]

TEMPLATE = ROOT / "template_opnsense_by_http_json.yaml"
FIXTURE = ROOT / "files" / "tests" / "gateway-status.json"


class GatewayTests(unittest.TestCase):

    @classmethod
    def setUpClass(cls):
        export = yaml.safe_load(
            TEMPLATE.read_text(encoding="utf-8")
        )["zabbix_export"]

        cls.gateway = next(
            rule for rule in export["templates"][0]["discovery_rules"]
            if rule["key"] == "opns.gateway.discovery"
        )

        cls.items = {
            item["key"]: item
            for item in cls.gateway["item_prototypes"]
        }

        cls.fixture = {
            item["name"]: item
            for item in json.loads(
                FIXTURE.read_text(encoding="utf-8")
            )["items"]
        }

    def test_discovery_retention(self):
        self.assertEqual(self.gateway["lifetime"], "30d")

    def test_item_count(self):
        self.assertEqual(len(self.items), 7)

    def test_native_status_item(self):
        self.assertIn(
            "opns.gw.status.native[{#GWSTATUSNAME}]",
            self.items
        )

    def test_monitoring_enabled_item(self):
        self.assertIn(
            "opns.gw.monitor.enabled[{#GWSTATUSNAME}]",
            self.items
        )

    def test_unavailable_measurement_handlers(self):
        for metric in ("delay", "loss", "stddev"):
            key = f"opns.gw.status.{metric}[{{#GWSTATUSNAME}}]"
            steps = self.items[key]["preprocessing"]

            self.assertTrue(
                any(
                    step.get("error_handler") == "DISCARD_VALUE"
                    for step in steps
                ),
                f"Missing discard handler for {metric}"
            )

    def test_healthy_gateway_fixture(self):
        gateway = self.fixture["WAN_PRIMARY"]
        self.assertEqual(gateway["status"], "none")
        self.assertNotEqual(gateway["monitor"], "~")

    def test_partial_loss_outage_fixture(self):
        gateway = self.fixture["WAN_BACKUP"]
        self.assertEqual(gateway["status"], "down")
        self.assertLess(float(gateway["loss"].rstrip(" %")), 100)

    def test_unmonitored_gateway_fixture(self):
        gateway = self.fixture["WAN_UNMONITORED"]
        self.assertEqual(gateway["monitor"], "~")

        for metric in ("delay", "loss", "stddev"):
            self.assertEqual(gateway[metric], "~")


if __name__ == "__main__":
    unittest.main(verbosity=2)
