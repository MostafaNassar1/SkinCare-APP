"""The photo models (Phase 3 Step 5): photo checks, face finder, pimples, lesion types,
wrinkles.

ONNX Runtime + OpenCV only (no PyTorch on the server). The steps are copied from the ml/ code that
measured the models; `python -m app.scripts.check_models` proves they give the same results. Every
model setting comes from models.json (frozen in ml/); the limits of the photo checks are in
photo_checks.py.
"""
