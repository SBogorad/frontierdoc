.PHONY: guard fuzz mutate run docker-up reset-demo

guard:
	bash scripts/pre_commit_guard.sh

fuzz:
	python3 scripts/contract_fuzzer.py

mutate:
	python3 scripts/mutation_verify.py

run:
	./run_web_console.sh

docker-up:
	docker compose up --build -d

reset-demo:
	curl -s -X POST http://localhost:4000/api/demo/reset | python3 -m json.tool
