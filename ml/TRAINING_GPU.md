# Training the pimple finder on the GPU laptop

The YOLO pimple finder needs an NVIDIA GPU (at least ~4 GB of GPU memory). Everything below was
checked on the development laptop with a tiny CPU run (`train_yolo.py --smoke`); only the GPU
install differs. Photos and models never go into the repository.

## 1. What to copy (USB drive)

| From the development laptop | To the GPU laptop | Size |
|---|---|---|
| `C:\SkinCareData\prepared\yolo_pimples\` | the same path | ~700 MB |
| `C:\SkinCareData\models\yolo11s.pt` | the same path | ~20 MB |

Another drive is fine too: then set `$env:SKINCARE_DATA_DIR = "D:\SkinCareData"` (for example)
before step 4. The original ACNE04 photos are **not** needed on the GPU laptop.

## 2. Install (once)

1. Install the latest **NVIDIA driver**, **Python 3.12** (python.org, "Add to PATH") and **Git**.
2. Check the GPU: open Task Manager → Performance → GPU, note its name and "Dedicated GPU memory".
3. In PowerShell:

```
git clone https://github.com/MostafaNassar1/SkinCare-APP.git
cd SkinCare-APP\ml
py -3.12 -m venv .venv
.venv\Scripts\activate
```

4. **PyTorch with CUDA** (not the CPU build): on <https://pytorch.org/get-started/locally/>
   choose Stable, Windows, Pip, Python, the newest CUDA, and run the command it shows, with the
   versions pinned as in `requirements.txt` (torch 2.15.0, torchvision 0.29.2), e.g.
   `pip install torch==2.15.0 torchvision==0.29.2 --index-url https://download.pytorch.org/whl/cuXXX`
5. The rest (Ultralytics WITHOUT its dependencies, so OpenCV stays at version 4):

```
pip install --no-deps ultralytics==8.4.201
pip install -r requirements.txt
yolo settings sync=False
```

6. Check that PyTorch sees the GPU (must print `True` and the GPU's name):

```
python -c "import torch; print(torch.cuda.is_available(), torch.cuda.get_device_name(0))"
```

## 3. Train

```
cd SkinCare-APP\ml
.venv\Scripts\activate
$env:PYTHONPATH = "."
python scripts/train_yolo.py
```

- It picks the largest batch the GPU can hold (`batch -1`) and stops by itself after 25 epochs
  without improvement on the validation photos (at most 150 epochs). Expect several hours.
- Keep the laptop plugged in and stop it from sleeping (Settings → Power → Screen and sleep → Never).
- If it stops (power cut, closed lid), continue from the last saved epoch:
  `yolo train resume model=C:\SkinCareData\prepared\yolo_runs\pimples\weights\last.pt`

## 4. Bring back

Copy `C:\SkinCareData\prepared\yolo_runs\pimples\` (weights `best.pt` + the results and plots)
back to the same path on the development laptop. The test-set evaluation (on all 174 test photos
and on the 50 checked ones) and the ONNX export are run from there.

---

# Fine-tuning session: runs A, B and C (prepared 2026-11-06)

v1 (trained 2026-11-05, RTX 5070 Laptop 8 GB) found only **16%** of the smallest pimples (under
20 px) and got clearly worse on selfie-like photos (validation AP50 0.50 → 0.41). Three runs, each
ONE change, each starting from v1, compared afterwards on the validation photos only:

| Run | Change | Data | Expected time |
|---|---|---|---|
| A | fixed batch of 4 instead of the automatic 1 | `yolo_pimples` (already on the GPU laptop) | ~1 h |
| B | 1,024 px tiles of the full-resolution photos (pimples at their real size) | `yolo_pimples_tiles` (new) | ~2 h |
| C | as B + one phone-like copy of every training tile | `yolo_pimples_tiles` (same folder) | ~4 h |

The three runs are independent: run them one after another (e.g. overnight).

## 1. Update the repository on the GPU laptop

Its copy still has the uncommitted launcher changes of 2026-11-05; they are now in the branch, so
discard them first:

```
cd D:\Development\Projects\skincare_ai\SkinCare-APP
git checkout -- ml/scripts/train_yolo.py
git checkout mostafa/feature/phase3-step3-pimple-detector
git pull
```

## 2. Copy (USB drive, ~2.6 GB)

| From the development laptop | To the GPU laptop's data folder | Size |
|---|---|---|
| `C:\SkinCareData\prepared\yolo_pimples_tiles\` | `...\SkinCareData\prepared\yolo_pimples_tiles\` | 2.5 GB |
| `C:\SkinCareData\models\yolo_pimples_v1.pt` | `...\SkinCareData\models\yolo_pimples_v1.pt` | 19 MB |

(`yolo_pimples_v1.pt` is v1's `best.pt`, SHA-256 `666a016c…`; if the GPU laptop still has
`yolo_runs\pimples_lr0025\weights\best.pt`, copying that file to `models\yolo_pimples_v1.pt` there
is the same.) `yolo_pimples\` is already on the GPU laptop from v1.

## 3. Train (one command per run)

```
cd D:\Development\Projects\skincare_ai\SkinCare-APP\ml
conda activate hsn
$env:SKINCARE_DATA_DIR = "D:\Development\Data\Datasets\Processed\SkinCareData"
$env:PYTHONPATH = "."
python scripts/train_yolo.py --run A --epoch-confidence
python scripts/train_yolo.py --run B --epoch-confidence
python scripts/train_yolo.py --run C --epoch-confidence
```

- If a run stops with **"CUDA out of memory"**, start it again with `--batch 2` added.
- Do **not** open `results.csv` in Excel while training (that stopped the first v1 run).
- A stopped run continues with `yolo train resume model=...\yolo_runs\pimples_<run>\weights\last.pt`.

## 4. Score them on validation (optional on the GPU laptop: much faster there)

```
python scripts/compare_models.py --model v1=yolo_pimples_v1.pt:whole `
    --model A=..\prepared\yolo_runs\pimples_A\weights\best.pt:whole `
    --model B=..\prepared\yolo_runs\pimples_B\weights\best.pt:tiled `
    --model C=..\prepared\yolo_runs\pimples_C\weights\best.pt:tiled
```

(a relative path starts in the data folder's `models\`; full paths work too:
`--model A=D:\...\yolo_runs\pimples_A\weights\best.pt:whole`). The test
photos are NOT used here.

## 5. Bring back

`...\prepared\yolo_runs\pimples_A\`, `pimples_B\`, `pimples_C\` (weights + results) and, if step 4
was run, the newest `...\prepared\yolo_evaluations\compare_val_*.json`.

---

# U-Net session: wrinkles + dark spots (Phase 3 Step 4, prepared 2026-11-23)

One run, "v1": a U-Net (ResNet34 encoder pretrained on ImageNet) learns wrinkles (FFHQ-Wrinkle)
and dark spots (MEMI-DS melasma) at 512 px. Checked on the development laptop with
`train_unet.py --smoke` and the tests. Expected time on the RTX 5070 Laptop: about 1 hour (at most
60 epochs, stops earlier after 15 epochs without improvement).

## 1. Update the repository on the GPU laptop

```
cd D:\Development\Projects\skincare_ai\SkinCare-APP
git status                      # must be clean; if not, stop and ask
git fetch
git checkout mostafa/feature/phase3-step4-segmentation
git pull
```

## 2. Copy (USB drive, ~0.1 GB)

| From the development laptop | To the GPU laptop's data folder |
|---|---|
| `C:\SkinCareData\prepared\unet_data\` (images, labels, index.json) | `...\SkinCareData\prepared\unet_data\` |

Nothing else is needed (no original photos). The pretrained ResNet34 weights (~85 MB) are
downloaded once by PyTorch on the first run: the laptop needs internet at the start.

## 3. Train

```
cd D:\Development\Projects\skincare_ai\SkinCare-APP\ml
conda activate hsn
$env:SKINCARE_DATA_DIR = "D:\Development\Data\Datasets\Processed\SkinCareData"
$env:PYTHONPATH = "."
python -c "import torch; print(torch.cuda.is_available(), torch.cuda.get_device_name(0))"
python scripts/train_unet.py --smoke          # 1 minute, CPU: checks the copy and the code
python scripts/train_unet.py                  # the real run "v1"
```

- One line per epoch: losses and the validation Dice of each channel; "* best" marks a new best.
- **"CUDA out of memory"**: start again with `--run v1b --batch 4` (and record it).
- **Stopped** (power, Windows Update restart): `python scripts/train_unet.py --resume`
  continues from the last finished epoch.
- Keep `workers` at 0 (the script does), the laptop plugged in, sleep off; do not open
  `results.csv` in Excel while it trains.
- **RAM limit (the student's rule): at most 60% of the RAM.** `skincare_ml/ram_guard.py` checks
  every 20 batches and stops cleanly (resumable) above 60% for the training or 90% for the whole
  laptop; each epoch's peak is in `results.csv` (`ram_peak_gb`, `ram_peak_share`).
- Check the USB copy first: `python scripts/verify_unet_data.py` (every file's SHA-256).
- The step-by-step version for the AI assistant on the GPU laptop is
  `Final Year Project\SkinCare_UNet_Handoff\AI_TRAINING_INSTRUCTIONS.md`.
- The test photos are never used here: choosing the cutoffs, severity limits and the one-time final
  test happen on the development laptop.

## 4. Bring back

`...\SkinCareData\prepared\unet_runs\v1\` (best.pt, last.pt, results.csv, settings.json and any
resumed_*.json) to `C:\SkinCareData\prepared\unet_runs\v1\` on the development laptop.

---

# Robustness round: runs D-H + severity grader + type model (Phase 3 Steps 7.2-7.5, prepared 2026-12-23)

The Step 7.1 benchmark (152 validation faces, 20 kinds of damage, scored as the app scores) showed
that run C, the app's model, finds 48% of the pimples on clean faces but only 23-30% on blurred,
shaken, small or noisy ones (severity right 69% clean, 34% on a "typical bad selfie"). Everything
below is trained in ONE trip to the GPU laptop by one command (`scripts/train_queue.py`):

| Step | What | Expected time (RTX 5070 Laptop) |
|---|---|---|
| D | YOLO11s from run C, faces at the app's size (400-1,050 px) + fresh random damage | 2-3 h |
| grader_b0, grader_b3 | severity grader (whole face -> mild / moderate / severe), 2 sizes | 1-2 h |
| type_app | type model retrained on app-scale, damaged close-ups | ~30 min |
| F | YOLO26s, same data | 2-4 h |
| H | YOLO26s + small-pimple output (P2) | 3-5 h |
| E | YOLO11m (bigger), same data | 4-6 h |
| G | YOLO26m (newer and bigger), same data | 5-7 h |
| benchmark | robustness benchmark of C and best / last of every run | 2-3 h |
| collect | copies the results into `bring_back\` | minutes |

About a day in total. Each step was checked on the development laptop with a tiny CPU run and the
tests. The test photos are NOT in the package: they never leave the development laptop.

## 1. Update the repository on the GPU laptop

```
cd D:\Development\Projects\skincare_ai\SkinCare-APP
git status                      # must be clean; if not, stop and ask
git fetch
git checkout mostafa/feature/phase3-step7-model-improvement
git pull
```

## 2. Copy (USB drive, ~1.8 GB)

Copy the CONTENTS of `C:\SkinCareData\gpu_package\SkinCareData\` (made by
`scripts/make_gpu_package.py`) INTO the GPU laptop's data folder
`D:\Development\Data\Datasets\Processed\SkinCareData\`, merging folders (Windows asks to merge:
yes; replace files: yes). Nothing there is deleted. `PACKAGE.json` lists every file (SHA-256 of the
weights).

## 3. Check, then start the queue

```
cd D:\Development\Projects\skincare_ai\SkinCare-APP\ml
conda activate hsn
$env:SKINCARE_DATA_DIR = "D:\Development\Data\Datasets\Processed\SkinCareData"
$env:PYTHONPATH = "."
python -c "import torch, torchvision; print(torch.cuda.is_available(), torch.cuda.get_device_name(0), torchvision.__version__)"
python -c "import ultralytics; print(ultralytics.__version__)"     # must be 8.4.201 (YOLO26)
python scripts/train_queue.py --plan      # lists the 10 steps, all "to run"
python scripts/train_queue.py             # the real round (about a day)
```

- If `ultralytics` is older than 8.4 (no YOLO26): `pip install ultralytics==8.4.201 --no-deps`.
  If `torchvision` is missing: install the one matching the installed torch from pytorch.org.
- Laptop plugged in, sleep off, Windows Update paused for the day; do not open files of a run in
  Excel while it trains.
- **Stopped** (power cut, restart, closed window): run `python scripts/train_queue.py` again.
  Finished steps are skipped; a YOLO run that stopped half-way continues from its last checkpoint.
- **"CUDA out of memory"**: the queue starts that run again with batch 2 by itself.
- **The computer runs out of memory (RAM)** or freezes: restart, run that step alone without
  helper processes, e.g. `python scripts/train_yolo.py --run E --epoch-confidence --resume --workers 0`
  (for a grader: `python scripts/train_severity_grader.py --variant b3 --workers 0`), then
  `python scripts/train_queue.py` again for the rest.
- A failed step does not stop the others; the end of the output says which failed, and
  `...\logs\ml\queue_<step>.log` has the details.
- Every YOLO run keeps a checkpoint every 10 (D) or 5 (E-H) epochs: do not delete them.

## 4. Bring back

Only the folder `...\SkinCareData\bring_back\` (weights, results.csv, plots, grader and type model
reports, benchmark results, logs; a few GB at most). On the development laptop it goes to
`C:\SkinCareData\bring_back_20261223\` (NOT merged into the data folder: it is checked first).
