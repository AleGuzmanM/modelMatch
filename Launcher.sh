#!/usr/bin/env bash

# Exporta las variables de .env
export $(grep -v '^#' .env | xargs)

# Borra archivos temporales de Python
find . | grep -E "(__pycache__|\.pyc|\.pyo$)" | xargs rm -rf

# Docker
docker compose down
#docker compose build
docker compose up
