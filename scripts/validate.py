#!/usr/bin/env python3
"""
Script de Validação para o Elemento 1 (E1)
Compara a saída de uma versão de teste (otimizada ou OpenMP) com a baseline sequencial.
Verifica:
1. Valores finais em *_average.txt (Temperatura, Pressão, etc.)
2. Evolução temporal em *_output.txt (Energia Total, Temperatura, etc.)
3. Conservação de energia e desvios numéricos
"""

import sys
import os
import glob

def find_file(directory, pattern):
    matches = glob.glob(os.path.join(directory, pattern))
    return matches[0] if matches else None

def read_average(file_path):
    if not file_path or not os.path.exists(file_path):
        return None
    with open(file_path, 'r') as f:
        lines = [line.strip() for line in f if line.strip()]
    if len(lines) < 3:
        return None
    # Última linha contém os valores médios calculados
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
    if not file_path or not os.path.exists(file_path):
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
    print(f"==================================================")
    print(f" Validação E1: Baseline [{baseline_dir}] vs Teste [{test_dir}]")
    print(f"==================================================")
    
    # 1. Procurar e comparar average
    f_avg_base = find_file(baseline_dir, "*average*.txt") or find_file(baseline_dir, "*average*.dat")
    f_avg_test = find_file(test_dir, "*average*.txt") or find_file(test_dir, "*average*.dat")

    avg_base = read_average(f_avg_base)
    avg_test = read_average(f_avg_test)

    if not avg_base or not avg_test:
        print(f"ERRO: Ficheiro de médias não encontrado (base: {f_avg_base}, test: {f_avg_test})")
        return False

    print("\n[1] Comparação de Médias Finais:")
    all_ok = True
    if avg_base["N"] != avg_test["N"]:
        print(f"  - N       : Base={avg_base['N']} | Teste={avg_test['N']} -> FALHA (N diferente!)")
        all_ok = False
    for key in ["T_avg", "P_avg", "PV_nT", "Z"]:
        vb = avg_base[key]
        vt = avg_test[key]
        diff = abs(vb - vt)
        rel_diff = diff / (abs(vb) + 1e-12)
        status = "OK" if (diff <= atol or rel_diff <= rtol) else "AVISO/FALHA"
        if status != "OK":
            all_ok = False
        print(f"  - {key:8s}: Base={vb:12.5f} | Teste={vt:12.5f} | Diff={diff:10.3e} | Rel={rel_diff:10.3e} -> {status}")

    # 2. Procurar e comparar output passo a passo
    f_out_base = find_file(baseline_dir, "*output*.txt") or find_file(baseline_dir, "*output*.dat")
    f_out_test = find_file(test_dir, "*output*.txt") or find_file(test_dir, "*output*.dat")

    out_base = read_output(f_out_base)
    out_test = read_output(f_out_test)

    if not out_base or not out_test:
        print(f"\nERRO: Ficheiros de série temporal não encontrados para comparação passo a passo.")
        all_ok = False
    else:
        if len(out_base) != len(out_test):
            print(f"\nERRO: Número de passos diferente (Base={len(out_base)}, Teste={len(out_test)})!")
            all_ok = False
        num_steps = min(len(out_base), len(out_test))
        print(f"\n[2] Comparação dos Passos Temporais ({num_steps} passos):")
        max_diff_E = 0.0
        max_rel_E = 0.0
        for b, t in zip(out_base, out_test):
            diff_E = abs(b["TotalE"] - t["TotalE"])
            rel_E = diff_E / (abs(b["TotalE"]) + 1e-12)
            if diff_E > max_diff_E:
                max_diff_E = diff_E
            if rel_E > max_rel_E:
                max_rel_E = rel_E

        print(f"  - Diferença Absoluta Máx em Energia Total: {max_diff_E:.6e}")
        print(f"  - Diferença Relativa Máx em Energia Total: {max_rel_E:.6e}")
        if max_rel_E > rtol and max_diff_E > atol:
            print("  -> ATENÇÃO: Desvio de energia acima da tolerância!")
            all_ok = False
        else:
            print("  -> OK: Energia total coerente com a referência.")

    print("\n==================================================")
    if all_ok:
        print("RESULTADO: VALIDAÇÃO APROVADA ✅")
    else:
        print("RESULTADO: FALHA NA VALIDAÇÃO ❌ (possível data race ou erro de arredondamento excessivo)")
    print("==================================================")
    return all_ok

if __name__ == "__main__":
    base = sys.argv[1] if len(sys.argv) > 1 else "baseline_seq"
    test = sys.argv[2] if len(sys.argv) > 2 else "pg64010_pg63948"
    sys.exit(0 if compare(base, test) else 1)
