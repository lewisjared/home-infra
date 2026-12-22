FROM python:3.12-slim-bookworm@sha256:632b142d1919e68b62ff253ce73cec78dc0ea7ae7809f096f50e36311ac3d0b2
ENV PYTHONUNBUFFERED=1 PIP_NO_CACHE_DIR=1
RUN python -m pip install --index-url https://download.pytorch.org/whl/cu124 \
    --extra-index-url https://pypi.org/simple 'torch==2.6.0+cu124' 'huggingface-hub==1.15.0'
RUN python -c "from huggingface_hub import snapshot_download; snapshot_download('hindsight-ai/hs-decide-1-flash', revision='75ac8fbc27d29b4a10a0dedc84ccfce9e71cc7f7', local_dir='/opt/decision-model')" \
    && python -m pip install 'torch==2.6.0+cu124' 'transformers==5.27.0' '/opt/decision-model/serving[server]' \
    && python -m pip check
ENV HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1
USER 65532:65532
ENTRYPOINT ["python", "/run/hindsight-decision/serve-tls.py"]
