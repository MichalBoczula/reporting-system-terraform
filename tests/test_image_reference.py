import unittest

from scripts.validate_image_reference import validate


class ImageReferenceTest(unittest.TestCase):
    def setUp(self):
        self.name = "ghcr.io/michalboczula/reporting-system-web"
        self.ref = {"image": self.name + "@sha256:" + "a" * 64, "commit": "b" * 40}

    def test_digest_and_commit(self):
        validate(self.ref, "web")

    def test_disallow_tag_wrong_component_and_short_commit(self):
        for reference, component in (
            ({**self.ref, "image": self.name + ":latest"}, "web"),
            (self.ref, "inference"),
            ({**self.ref, "commit": "1234567"}, "web"),
        ):
            with self.subTest(reference=reference, component=component), self.assertRaises(ValueError):
                validate(reference, component)
