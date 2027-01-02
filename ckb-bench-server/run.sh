set -e
pip install qiniu
pip install discord
bash script/benchmark.sh setup
trap 'bash script/benchmark.sh clean' EXIT
bash script/benchmark.sh run
trap - EXIT
bash script/benchmark.sh clean
python script/gen_report.py
report=`cat demo.md`
export GITHUB_TOKEN=${GITHUB_TOKEN}
bash script/ok.sh add_comment nervosnetwork/acceptance-internal 1222 "$report"
