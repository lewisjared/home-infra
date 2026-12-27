validate:
	bash scripts/validate.sh

test-alerts:
	bash scripts/test-alerts.sh

watch:
	watch flux get kustomizations

ctx-prod:
	kubectl config use-context home-prod
