"""The photo models (Phase 3 Step 5.2): face finder, pimples, lesion types, wrinkles.

ONNX Runtime + OpenCV only (no PyTorch on the server). The steps are copied from the ml/ code that
measured the models; `python -m app.scripts.check_models` proves they give the same results. Every
setting comes from models.json (frozen in ml/), nothing is decided here.
"""
