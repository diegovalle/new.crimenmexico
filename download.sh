#!/bin/bash
# shellcheck disable=SC2001
set -euox pipefail #exit on error, undefined and prevent pipeline errors
IFS=$'\n\t'

SNSP_DIR=clean/snsp-data

extract_link() {
  local url="$1"
  local regex="$2"

  curl "$url" | grep -P --ignore-case "$regex" | grep -oP '(?<=href=")[^"]*'
}

append_download() {
  local url="$1"
  if [[ "$url" == *\?* ]]; then
    printf '%s\n' "${url}&download=1"
  else
    printf '%s\n' "${url}?download=1"
  fi
}

download_and_unzip() {
  local url="$1"
  local regex="$2"
  local filename="$3"
  local sharepoint="${4:-false}"

  local link
  link=$(extract_link "$url" "$regex")

  echo "-==============-"
  echo "Downloading: $link"
  echo "Filename: $filename"
  echo "-==============-"

  # Download the ZIP file. Add &download=1" to force sharepoint to download
  if [[ "$sharepoint" != "true" ]]; then
    wget -q -O "$SNSP_DIR"/"$filename".zip "$(append_download "$link")"
  else
    download_sharepoint "$link" "$filename"
  fi
  biggest_file=$(unzip -l "$SNSP_DIR"/"$3".zip | grep -P "^[ 0-9]+\d{4}-\d{2}-\d{2}" | sort -k 1 -nr | sed 's/\S   /|/g' | cut -d'|' -f 2 | head -n 1)
  unzip -o "$SNSP_DIR"/"$filename".zip "$biggest_file" -d "$SNSP_DIR"
  mv "$SNSP_DIR"/"$biggest_file" "$SNSP_DIR"/"$filename"
}

download_sharepoint() {
  local share_url="$1"
  local filename="$2"
  local output="$SNSP_DIR"/"$filename".zip

  # Extract the SharePoint site and personal path
  local base="${share_url%%/_layouts/*}"
  base="${base#https://}"

  # Extract query parameters
  local query="${share_url#*\?}"
  local id share

  id=$(printf '%s' "$query" | sed -n 's/.*[?&]*id=\([^&]*\).*/\1/p')
  share=$(printf '%s' "$query" | sed -n 's/.*[?&]*share=\([^&]*\).*/\1/p')

  if [[ -z "$id" || -z "$share" ]]; then
    echo "Could not extract id or share token" >&2
    return 1
  fi

  local url="https://${base}/_layouts/15/download.aspx?SourceUrl=${id}&share=${share}"

  wget --content-disposition -O "$output" "$url"

  # Verify that the downloaded file is actually a ZIP
  if [[ $? -ne 0 ]] || ! file "$output" | grep -q 'Zip archive'; then
    echo "Download failed or response is not a ZIP file" >&2
    rm -f "$output"
    return 1
  fi
}

download_municipal() {
  local url="$1"
  local regex="$2"

  local link
  link=$(extract_link "$url" "$regex")

  wget -O "$SNSP_DIR"/"$filename".zip "$link&download=1"
  biggest_file=$(unzip -l "$SNSP_DIR"/"$3".zip | grep -P "^[ 0-9]+\d{4}-\d{2}-\d{2}" | sort -k 1 -nr | sed 's/   /|/g' | cut -d'|' -f 2 | head -n 1)
  unzip -o "$SNSP_DIR"/"$filename".zip "$biggest_file" -d "$SNSP_DIR"
  mv "$SNSP_DIR"/"$biggest_file" "$SNSP_DIR"/"$filename"
}

concat_csvs() {
  local file1="$1"
  local file2="$2"
  local output="$3"

  sed -i -e '$a\' "$SNSP_DIR"/"$file1"
  {
    cat "$SNSP_DIR"/"$file1"
    tail -n +2 -q "$SNSP_DIR"/"$file2"
  } >"$SNSP_DIR"/"$output"
}

compare_headers() {
  # Capture the output of the first command
  output1=$(head -n 1 "$SNSP_DIR"/"$1" | iconv -f windows-1252 -t ASCII//TRANSLIT)
  # Capture the output of the second command
  output2=$(head -n 1 "$SNSP_DIR"/"$2" | iconv -f UTF-8 -t ASCII//TRANSLIT)

  # Use the '!=' operator to check for inequality
  if [ "$output1" != "$output2" ]; then
    echo "Headers are different $1 $2"
    return 1
  else
    # Outputs are equal
    return 0
  fi
}

DOWNLOAD_URL="https://www.gob.mx/sesnsp/acciones-y-programas/datos-abiertos-de-incidencia-delictiva?state=published"
TEXT_FUERO_COMUN_ESTADOS="2015[ ]*-[ ]*2025 \(Fuero Com&uacute;n[ ]*-[ ]*Delitos\). Incidencia delictiva estatal"
TEXT_FUERO_COMUN_ESTADOS_VICTIMAS="2015[ ]*-[ ]*2025 \(Fuero Com&uacute;n[ ]*-[ ]*V&iacute;ctimas\). Incidencia delictiva estatal"
TEXT_FUERO_COMUN_MUNICIPIOS="2015[ ]*-[ ]*2025 \(Fuero Com&uacute;n[ ]*-[ ]*Delitos\). Incidencia Delictiva municipal"

# Download metodología de 2015-2025
download_and_unzip "$DOWNLOAD_URL" "$TEXT_FUERO_COMUN_ESTADOS" "estados2015.csv"

download_and_unzip "$DOWNLOAD_URL" "$TEXT_FUERO_COMUN_ESTADOS_VICTIMAS" "estados_victimas2015.csv"

download_and_unzip "$DOWNLOAD_URL" "$TEXT_FUERO_COMUN_MUNICIPIOS" "municipios2015.csv"

# Download metodología 2026 a la fecha
download_and_unzip "$DOWNLOAD_URL" ".*2026 \(Fuero com.*?n[ ]*-[ ]*Delitos\). Incidencia delictiva estatal" "estados2026.csv" true

download_and_unzip "$DOWNLOAD_URL" ".*2026 \(Fuero com.*?n[ ]*-[ ]*V.*?ctimas\). Incidencia delictiva estatal" "estados_victimas2026.csv" true

download_and_unzip "$DOWNLOAD_URL" ".*2026 \(Fuero com.*?n[ ]*-[ ]*Delitos\). Incidencia delictiva municipal" "municipios2026.csv" true

compare_headers "estados2015.csv" "estados2026.csv"
compare_headers "estados_victimas2015.csv" "estados_victimas2026.csv"
compare_headers "municipios2015.csv" "municipios2026.csv"

# Recode new age categories in estados_victimas2026.csv
Rscript R/group_estados_victimas.R

Rscript R/clean_RNID_files.R

concat_csvs "estados2015.csv" "estados2026.csv" "estados.csv"
concat_csvs "estados_victimas2015.csv" "estados_victimas2026.csv" "estados_victimas.csv"
concat_csvs "municipios2015.csv" "municipios2026.csv" "municipios.csv"

rm -rf "$SNSP_DIR"/*.zip
rm -rf "$SNSP_DIR"/municipios2016.csv
rm -rf "$SNSP_DIR"/municipios2015.csv
rm -rf "$SNSP_DIR"/estados2026.csv
rm -rf "$SNSP_DIR"/estados2015.csv
rm -rf "$SNSP_DIR"/estados_victimas2026.csv
rm -rf "$SNSP_DIR"/estados_victimas2015.csv
