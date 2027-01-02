#!/usr/bin/env python3
"""Measures TinyCLIP (Microsoft, MIT license) on 1,000 labeled photos, one for each ImageNet class, and converts it to Core ML.
Runs in .github/workflows/model.yml. The photos are only used there."""
import glob, json, os, re, sys
import numpy as np, torch
from PIL import Image
from transformers import CLIPModel, CLIPTokenizer
NAME = os.environ.get("MODEL", "wkcn/TinyCLIP-ViT-40M-32-Text-19M-LAION400M")
model = CLIPModel.from_pretrained(NAME).eval(); tok = CLIPTokenizer.from_pretrained("openai/clip-vit-base-patch32")
size = model.config.vision_config.image_size
print("MODEL", NAME, "image params", sum(p.numel() for p in model.vision_model.parameters()) // 10**6, "M, text", sum(p.numel() for p in model.text_model.parameters()) // 10**6, "M, size", size, "dim", model.config.projection_dim, flush=True)
MEAN = np.array([.48145466, .4578275, .40821073]); STD = np.array([.26862954, .26130258, .27577711])
def load(f):
    # Squashed to a square, like the app does, so nothing at the edges is lost.
    return torch.tensor(((np.asarray(Image.open(f).convert("RGB").resize((size, size), Image.BICUBIC), float) / 255 - MEAN) / STD).transpose(2, 0, 1)[None]).float()
def text(t):
    ids = tok(t, padding="max_length", max_length=77, truncation=True, return_tensors="pt")
    with torch.no_grad(): e = model.text_projection(model.text_model(input_ids=ids.input_ids).pooler_output)
    return torch.nn.functional.normalize(e, dim=-1).numpy()
files = sorted(glob.glob("images/*.JPEG")); names = [re.sub(r"^n\d+_", "", os.path.basename(f)[:-5]).replace("_", " ").lower() for f in files]
with torch.no_grad(): X = np.concatenate([torch.nn.functional.normalize(model.visual_projection(model.vision_model(pixel_values=load(f)).pooler_output), dim=-1).numpy() for f in files])
wn = json.load(open("groups.json")) if os.path.exists("groups.json") else {}
plain = ["a photo", "a picture of something", "a photo of an object", "a photo of a person", "a photo of a place", "a photo of an animal", "a photo of food", "a photo of a room", "a photo of a landscape", "a screenshot", "a blurry photo", "a photo of a building", "a photo of a vehicle", "a close-up photo", "a photo taken outdoors", "a photo taken indoors"]
N = text(plain)
T = text([f"a photo of a {n}" for n in names]); print("zero-shot top-1 %.3f top-5 %.3f" % (np.mean((X @ T.T).argmax(1) == np.arange(len(names))), np.mean([i in np.argsort(-(X[i] @ T.T))[:5] for i in range(len(names))])), flush=True)
first = [i for i, f in enumerate(files)]
dogs = {i for i, f in enumerate(files) if 2085620 <= int(os.path.basename(f)[1:9]) <= 2113978}
cats = {i for i, f in enumerate(files) if os.path.basename(f)[1:9] in ("02123045", "02123159", "02123394", "02123597", "02124075")}
birds = {i for i, f in enumerate(files) if 1514668 <= int(os.path.basename(f)[1:9]) <= 2058221 and not 1629819 <= int(os.path.basename(f)[1:9]) <= 1882714}
truth = {"dog": dogs, "dogs": dogs, "puppy": dogs, "cat": cats, "bird": birds}
ways = {"bare": lambda q: text([q]), "photo of": lambda q: text([f"a photo of {q}"]), "three": lambda q: text([q, f"a photo of {q}", f"a {q} photo"]).mean(0, keepdims=True)}
for way, make in ways.items():
    for q, good in truth.items():
        v = make(q); v /= np.linalg.norm(v); s = (X @ v.T)[:, 0]; m = s - (X @ N.T).mean(1); o = np.argsort(-m); k = len(good)
        g, b = m[sorted(good)], np.delete(m, sorted(good))
        print(f"{way:9} {q:6} {k:3} right, found in top {k}: {np.mean([i in good for i in o[:k]]):.2f} | margin right p10 {np.percentile(g, 10):.3f} middle {np.median(g):.3f} | wrong middle {np.median(b):.3f} p99 {np.percentile(b, 99):.3f} max {b.max():.3f}")
print("-- phrases")
for q in ["beach", "rainy street", "rain", "umbrella", "coffee", "mountains", "city at night", "castle", "snow", "sunset", "food", "flowers", "car", "cozy interior", "people", "brutalist architecture", "a boat on a lake", "giraffe", "a wedding", "a birthday cake", "a spaceship on mars", "a skyscraper made of cheese"]:
    v = text([q, f"a photo of {q}", f"a {q} photo"]).mean(0, keepdims=True); v /= np.linalg.norm(v); m = (X @ v.T)[:, 0] - (X @ N.T).mean(1); o = np.argsort(-m)[:7]
    print(f"{q:28}", ", ".join(f"{names[i]} {m[i]:.3f}" for i in o), "| p99 %.3f" % np.percentile(m, 99), flush=True)
if "--convert" not in sys.argv: sys.exit()

import coremltools as ct, coremltools.optimize.coreml as cto
class See(torch.nn.Module):
    def __init__(s): super().__init__(); s.m = model
    def forward(s, x): return torch.nn.functional.normalize(s.m.visual_projection(s.m.vision_model(pixel_values=(x - torch.tensor(MEAN).float().view(1, 3, 1, 1)) / torch.tensor(STD).float().view(1, 3, 1, 1)).pooler_output), dim=-1)
class Read(torch.nn.Module):
    def __init__(s): super().__init__(); s.m = model.text_model; s.p = model.text_projection
    def forward(s, ids):
        # Written out, because the library's own mask and search for the end don't convert.
        h = s.m.embeddings.token_embedding(ids) + s.m.embeddings.position_embedding.weight[None]
        mask = torch.full((77, 77), -1e4).triu(1)[None, None]
        for layer in s.m.encoder.layers:
            out = layer(h, attention_mask=mask) if "causal_attention_mask" not in layer.forward.__code__.co_varnames else layer(h, attention_mask=None, causal_attention_mask=mask)
            h = out[0] if isinstance(out, tuple) else out
        h = s.m.final_layer_norm(h); end = (ids == 49407).float(); end = end * (torch.cumsum(end, 1) == 1).float() # the first end mark
        return torch.nn.functional.normalize(s.p((h * end[..., None]).sum(1)), dim=-1)
see, read = See().eval(), Read().eval(); os.makedirs("out", exist_ok=True)
ids = tok(["a photo of a dog"], padding="max_length", max_length=77, return_tensors="pt").input_ids
print("text check", float((torch.tensor(text(["a photo of a dog"])) @ read(ids).detach().T)[0, 0]))
with torch.no_grad(): ts, tr = torch.jit.trace(see, torch.rand(1, 3, size, size)), torch.jit.trace(read, ids.int())
a = ct.convert(ts, inputs=[ct.ImageType("image", (1, 3, size, size), scale=1 / 255, color_layout=ct.colorlayout.RGB)], outputs=[ct.TensorType("embedding")], minimum_deployment_target=ct.target.iOS17, compute_precision=ct.precision.FLOAT16)
b = ct.convert(tr, inputs=[ct.TensorType("ids", (1, 77), dtype=np.int32)], outputs=[ct.TensorType("embedding")], minimum_deployment_target=ct.target.iOS17, compute_precision=ct.precision.FLOAT16)
small = cto.OptimizationConfig(global_config=cto.OpPalettizerConfig(mode="kmeans", nbits=int(os.environ.get("BITS", "6")), weight_threshold=2048))
for m, n in ((a, "PhotoEncoder"), (b, "WordEncoder")):
    m = cto.palettize_weights(m, small); m.author = "Microsoft TinyCLIP, converted for Curator"; m.license = "MIT"; m.save(f"out/{n}.mlpackage")
os.system("du -sh out/*")
from huggingface_hub import hf_hub_download
import shutil; shutil.copy(hf_hub_download("openai/clip-vit-base-patch32", "merges.txt"), "out/merges.txt")
json.dump({"negatives": N.round(5).tolist(), "check": {"ids": ids[0].tolist(), "text": text(["a photo of a dog"])[0].round(5).tolist()}, "tokens": {t: tok(t).input_ids for t in ["a photo of a dog", "rainy street in Paris", "golden-hour beach, 2024!", "café tables", "don't look"]}}, open("out/check.json", "w"))
