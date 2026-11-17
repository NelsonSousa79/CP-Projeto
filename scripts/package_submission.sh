#!/bin/bash
# Script de empacotamento da entrega final para o E1
# Garante que o ZIP respeita todas as regras do enunciado.

GROUP_ID="${1:-pg64010_pg63948}"
REPORT_PDF="$2"

echo "=== A preparar entrega para o grupo: $GROUP_ID ==="

SOURCE_FOLDER="$GROUP_ID"
if [ ! -d "$SOURCE_FOLDER" ]; then
    # Tentar ordem inversa se existir
    ALT_FOLDER="pg63948_pg64010"
    if [ -d "$ALT_FOLDER" ]; then
        SOURCE_FOLDER="$ALT_FOLDER"
    else
        echo "ERRO: Diretório fonte '$SOURCE_FOLDER' não encontrado!"
        exit 1
    fi
fi

STAGING_DIR="/tmp/$GROUP_ID"
rm -rf "$STAGING_DIR"
mkdir -p "$STAGING_DIR/src"

# Copiar Makefile, inputdata.txt e código-fonte
cp "$SOURCE_FOLDER/Makefile" "$STAGING_DIR/"
cp "$SOURCE_FOLDER/inputdata.txt" "$STAGING_DIR/"
cp "$SOURCE_FOLDER/src/"* "$STAGING_DIR/src/"

# Copiar relatório PDF se fornecido
if [ -n "$REPORT_PDF" ] && [ -f "$REPORT_PDF" ]; then
    cp "$REPORT_PDF" "$STAGING_DIR/relatorio.pdf"
    echo "Relatório incluído: $REPORT_PDF"
else
    echo "AVISO: Nenhum PDF de relatório fornecido! Lembra-te de o incluir antes da submissão final."
fi

# Verificar se existem binários acidentais na pasta
if ls "$STAGING_DIR" | grep -E "(md|\.o$|\.dat$|\.xyz$)"; then
    echo "ERRO: Ficheiros não permitidos encontrados na pasta de entrega!"
    exit 1
fi

# Gerar o arquivo ZIP
ZIP_NAME="${GROUP_ID}.zip"
cd /tmp
zip -r "$ZIP_NAME" "$GROUP_ID" -x "*.git*" "*.DS_Store*"

mv "$ZIP_NAME" "$OLDPWD/"
rm -rf "$STAGING_DIR"

echo "=========================================="
echo "ZIP criado com sucesso: $ZIP_NAME"
echo "Conteúdo do ZIP:"
unzip -l "$OLDPWD/$ZIP_NAME"
echo "=========================================="
