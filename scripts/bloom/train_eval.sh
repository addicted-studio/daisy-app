#!/bin/zsh
# Bloom: train one LoRA and score its checkpoints on the four benches (10.12.2026).
#   train_eval.sh NAME MODEL DATA_DIR ITERS LR LAYERS RANK "STEPS" [BATCH ACCUM]
# Run from a folder with venv/, src/ (the scripts and benches, as on the M1) and DATA_DIR.
set -u
name=$1 model=$2 data=$3 iters=$4 lr=$5 layers=$6 rank=$7 steps=$8 batch=${9:-1} accum=${10:-4}
cfg=$name.yaml
cat > $cfg <<Y
lora_parameters:
  rank: $rank
  scale: 20.0
  dropout: 0.0
Y
nice -n 10 venv/bin/python -m mlx_lm lora --model $model --train --data $data --adapter-path ad_$name -c $cfg \
  --batch-size $batch --grad-accumulation-steps $accum --grad-checkpoint --iters $iters --num-layers $layers \
  --learning-rate $lr --steps-per-report 50 --steps-per-eval 200 --save-every 100 --max-seq-length 320 || { echo TRAINFAIL; exit 1; }
export BLOOM_MODEL=$model
for s in ${=steps}; do n=ck_${name}_$s; mkdir -p $n; cp ad_$name/adapter_config.json $n/; cp ad_$name/000${s}_adapters.safetensors $n/adapters.safetensors
  echo "== $name $s"
  for set in "live-rules.jsonl live-phrases.jsonl bloom-dict.tsv live" "rules.jsonl corpus.jsonl bloom-dict.tsv main" \
             "heldout/rules.jsonl corpus-heldout.jsonl bloom-dict.tsv ho" "en-ho-rules.jsonl en-ho-corpus.jsonl bloom-dict-en.tsv en"; do
    a=(${=set}); o=r_${name}_${s}_${a[4]}
    nice -n 10 venv/bin/python -I src/bloom3_infer.py $n src/${a[3]} src/${a[1]} $o.jsonl 2>&1 | grep median
    python3 -I src/merge.py src/${a[3]} src/${a[1]} $o.jsonl ${o}_m.jsonl
    python3 -I src/score.py src/${a[2]} src/${a[1]} ${o}_m.jsonl | sed -n 3p
  done
done
echo ALLDONE
