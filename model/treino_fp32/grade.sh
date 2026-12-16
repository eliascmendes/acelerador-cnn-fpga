for cb in "" AVX2 AVX COMPATIBLE SSE4_2; do for t in 1 2 4 6 8 12 16; do for e in "" "mkldnn=0" "norm=tdiv"; do
[ "$e" = "norm=tdiv" ] && [ -n "$cb" ] && continue
printf "cbwr=%-10s " "$cb"; MKL_CBWR=$cb .venv/bin/python fino.py thr=$t $e; done; done; done
