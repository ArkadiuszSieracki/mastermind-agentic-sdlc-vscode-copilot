---
name: expert-ml
description: "Expert ML analysis: training pipeline, overfitting, validation, hyperparameters, and inference optimization."
argument-hint: "Provide model/training changes; the skill will return an ML quality checklist and acceptance criteria."
---

# Expert ML

## When to use

- The change affects the model, training, validation, or inference.

## Checklist

1. The validation strategy limits overfitting (split, cross-validation, or justified holdout).
2. Training metric tracking is complete (train/val and target metrics).
3. Bias/class imbalance risk is evaluated and addressed.
4. Hyperparameters have a clear tuning plan and stopping criterion.
5. The data pipeline has explicit preprocessing and input quality control.
6. Inference optimization (batching/quantization/pruning) is considered when required by SLA.

## Output

- List of blockers and warnings
- Recommended training/validation strategy
- Model acceptance criteria before merge
