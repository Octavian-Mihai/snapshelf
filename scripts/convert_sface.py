"""One-time conversion of OpenCV Zoo's SFace (ONNX, Apache-2.0) to Core ML.

Usage: python convert_sface.py face_recognition_sface_2021dec.onnx Resources/SFace.mlpackage
Needs (Python 3.12): torch==2.7.0 onnx onnx2torch coremltools onnxruntime numpy
"""
import sys

import coremltools as ct
import numpy as np
import onnx
import onnxruntime
import torch
from onnx import numpy_helper
from onnx2torch import convert

source, target = sys.argv[1], sys.argv[2]
model = onnx.load(source)

# The graph lists its weights as inputs too; keep only the image input.
weights = {w.name for w in model.graph.initializer}
for value in [v for v in model.graph.input if v.name in weights]:
    model.graph.input.remove(value)
# MXNet exports leave a "spatial" attribute that newer converters reject.
for node in model.graph.node:
    if node.op_type == "BatchNormalization":
        for attr in [a for a in node.attribute if a.name == "spatial"]:
            node.attribute.remove(attr)

torch_model = convert(model).eval()
example = torch.rand(1, 3, 112, 112) * 255
traced = torch.jit.trace(torch_model, example)
mlmodel = ct.convert(
    traced,
    inputs=[ct.TensorType(name="image", shape=(1, 3, 112, 112))],
    outputs=[ct.TensorType(name="embedding")],
    convert_to="mlprogram",
    compute_precision=ct.precision.FLOAT16,
    minimum_deployment_target=ct.target.macOS13,
)
mlmodel.license = "Apache-2.0 (SFace, from github.com/opencv/opencv_zoo)"
mlmodel.save(target)

# Check the converted model against the original.
reference = onnxruntime.InferenceSession(source, providers=["CPUExecutionProvider"])
name = reference.get_inputs()[0].name
worst = 1.0
for seed in range(5):
    x = np.random.default_rng(seed).uniform(0, 255, (1, 3, 112, 112)).astype(np.float32)
    a = reference.run(None, {name: x})[0].ravel()
    b = mlmodel.predict({"image": x})["embedding"].ravel()
    worst = min(worst, float(a @ b / np.linalg.norm(a) / np.linalg.norm(b)))
print("lowest cosine similarity to the original:", worst)
assert worst > 0.99
