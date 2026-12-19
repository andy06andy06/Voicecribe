"""下載 chinese-hubert-base（TencentGameMate，MIT 授權，約 378 MB），取前 8 層轉成 int8 ONNX（約 93 MB）。只需執行一次。
另外需要：pip install torch transformers onnx"""
from pathlib import Path
import torch
from onnxruntime.quantization import QuantType, quantize_dynamic
from transformers import HubertModel

OUT = Path(__file__).parent / "data"
LAYERS = 8


class Features(torch.nn.Module):
    def __init__(self, model):
        super().__init__()
        self.model = model

    def forward(self, x):
        return self.model(x).last_hidden_state


OUT.mkdir(exist_ok=True)
model = HubertModel.from_pretrained("TencentGameMate/chinese-hubert-base", revision="fce0375452b1dd6c080ac3248d423d4d037bc831", attn_implementation="eager").eval()
model.encoder.layers = model.encoder.layers[:LAYERS]
model.config.num_hidden_layers = LAYERS
full = OUT / "hubert8.onnx"
torch.onnx.export(Features(model), (torch.zeros(1, 32000),), str(full), input_names=["x"], output_names=["y"],
                  dynamic_axes={"x": {1: "t"}, "y": {1: "f"}}, opset_version=17, dynamo=False)
quantize_dynamic(str(full), str(OUT / "hubert8-int8.onnx"), weight_type=QuantType.QUInt8, op_types_to_quantize=["MatMul", "Gemm"])
full.unlink()
print("完成", OUT / "hubert8-int8.onnx")
