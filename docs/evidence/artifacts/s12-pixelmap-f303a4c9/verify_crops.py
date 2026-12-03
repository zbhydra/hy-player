from collections import Counter
from hashlib import sha256
import json
from pathlib import Path

from PIL import Image, ImageChops


def matching_centers(image, color):
    pixels = image.load()
    return sum(
        all(pixels[x + dx, y + dy] == color for dx in (-1, 0, 1) for dy in (-1, 0, 1))
        for y in range(1, image.height - 1)
        for x in range(1, image.width - 1)
    )


root = Path(__file__).resolve().parent
for row in (root / "SHA256SUMS.txt").read_text(encoding="utf-8").splitlines():
    expected, relative = row.split("  ", 1)
    assert sha256((root / relative).read_bytes()).hexdigest() == expected, relative

observations = json.loads((root / "capture-check.json").read_bytes())
report = json.loads((root / "pixel-evidence.json").read_bytes())
for kind, result in report.items():
    left, top, right, bottom = result["screenRoi"]
    colors = {
        "singlePremultiply": tuple(result["singlePremultiplyRgb"]),
        "doublePremultiply": tuple(result["historicalDoublePremultiplyRgb"]),
        "opaqueControl": tuple(result["opaqueRgb"]),
    }
    crops = {}
    for sample in result["frames"]:
        path = root / sample["crop"]
        assert sha256(path.read_bytes()).hexdigest() == sample["cropSha256"], path
        with Image.open(path) as file:
            image = file.convert("RGB")
        assert image.size == (right - left, bottom - top), path
        counts = Counter(image.get_flattened_data())
        for name, color in colors.items():
            expected = sample["exactColors"][name]
            assert counts[color] == expected["exactPixels"], (path, name)
            assert matching_centers(image, color) == expected["exact3x3Centers"], (path, name)
        if sample["sample"] in {"gap", "after-clear"}:
            assert counts == {(18, 37, 48): image.width * image.height}, path
        crops[sample["sample"]] = image
    assert not ImageChops.difference(crops["first"], crops["backward"]).getbbox(), kind
    assert not ImageChops.difference(crops["gap"], crops["after-clear"]).getbbox(), kind
    print(f"{kind}: {len(crops)} crops matched")

cancel = observations["vobSubSecondPickerCancel"]
with Image.open(root / cancel["crop"]) as after_cancel, Image.open(root / "vob/vob-backward-crop.png") as before_cancel:
    assert not ImageChops.difference(after_cancel.convert("RGB"), before_cancel.convert("RGB")).getbbox()
print("VobSub: cancel crop matched the previous paused frame")
