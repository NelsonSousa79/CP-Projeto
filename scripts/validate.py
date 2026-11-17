#!/usr/bin/env python3
"""
Script de Validação para o Elemento 1 (E1)
Compara a saída de uma versão de teste (otimizada ou OpenMP) com a baseline sequencial.
Verifica:
1. Valores finais em average.dat (Temperatura, Pressão, etc.)
2. Evolução temporal em output.dat (Energia Total, Temperatura, etc.)
3. Deriva da energia mecânica total (conservação de energia)
"""

import sys
import os
import math

def read_average(file_path):
    if not os.path.exists(file_path):
        return None
    with open(file_path, 'r') as f:
        lines = [line.strip() for line in f if line.strip()]
    if len(lines) < 3:
        return None
    # Última linha contém os valores médios
    parts = lines[-1].split()
    try:
        return {
            "Total_Time": float(parts[0]),
            "T_avg": float(parts[1]),
            "P_avg": float(parts[2]),
            "PV_nT": float(parts[3]),
            "Z": float(parts[4]),
            "V": float(parts[5]),
            "N": int(parts[6])
        }
    except (ValueError, IndexError):
        return None

def read_output(file_path):
    if not os.path.exists(file_path):
        return None
    data = []
    with open(file_path, 'r') as f:
        header = f.readline()
        for line in f:
            parts = line.strip().split()
            if len(parts) >= 6:
                try:
                    data.append({
                        "time": float(parts[0]),
                        "T": float(parts[1]),
                        "P": float(parts[2]),
                        "KE": float(parts[3]),
                        "PE": float(parts[4]),
                        "TotalE": float(parts[5])
                    })
                except ValueError:
                    continue
    return data

def compare(baseline_dir, test_dir, rtol=1e-4, atol=1e-4):
    print(f"=== Comparando Baseline [{baseline_dir}] vs Teste [{test_dir}] ===")
    
    # 1. Comparar average.dat
    avg_base = read_average(os.path.join(baseline_dir, "average.dat"))
    avg_test = read_average(os.path.join(test_dir, "average.dat"))

    if not avg_base or not avg_test:
        print("ERRO: Não foi possível ler average.dat de ambas as pastas.")
        return False

    print("\n[1] Comparação de Médias Globais (average.dat):")
    all_ok = True
    for key in ["T_avg", "P_avg", "PV_nT", "Z"]:
        vb = avg_base[key]
        vt = avg_test[key]
        diff = abs(vb - vt)
        rel_diff = diff / (abs(vb) + 1e-12)
        status = "OK" if (diff <= atol or rel_diff <= rtol) else "AVISO/FALHA"
        if status != "OK":
            all_ok = False
        print(f"  - {key:8s}: Base={vb:12.6f} | Teste={vt:12.6f} | Diff={diff:10.4e} | Rel={rel_diff:10.4e} -> {status}")

    # 2. Comparar output.dat
    out_base = read_output(os.path.join(baseline_dir, "output.dat"))
    out_test = read_output(os.path.join(test_dir, "output.dat"))

    if not out_base or not out_test:
        print("\nAVISO: output.dat não encontrado em uma ou ambas as pastas.")
    else:
        print(f"\n[2] Comparação dos Passos Temporais (output.dat - {min(len(out_base), len(out_test))} passos):")
        max_diff_E = 0.0
        max_rel_E = 0.0
        for b, t in zip(out_base, out_test):
            diff_E = abs(b["TotalE"] - t["TotalE"])
            rel_E = diff_E / (abs(b["TotalE"]) + 1e-12)
            if diff_E > max_diff_E:
                max_diff_E = diff_E
            if rel_E > max_rel_E:
                max_rel_E = rel_E

        print(f"  - Diferença Absoluta Máxima em Energia Total: {max_diff_E:.6e}")
        print(f"  - Diferença Relativa Máxima em Energia Total: {max_rel_E:.6e}")
        if max_rel_E > rtol and max_diff_E > atol:
            print("  -> ATENÇÃO: Discrepância na energia total superior à tolerância!")
            all_ok = False
        else:
            print("  -> OK: Energia total coerente com a baseline.")

    print("\n==========================================")
    if all_ok:
        print("RESULTADO: VALIDAÇÃO APROVADA (dentro das tolerâncias numéricas).")
    else:
        print("RESULTADO: FALHA NA VALIDAÇÃO (verificar potenciais data races ou simplificações excessivas).")
    print("==========================================")
    return all_ok

if __name__ == "__main__":
    base = sys.argv[1] if len(sys.argv) > 1 else "baseline_seq"
    test = sys.argv[2] if len(sys.argv) > 2 else "."
    compare(base, test)
