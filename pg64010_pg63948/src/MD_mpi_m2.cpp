/*
 MD_mpi_m2.cpp - Fase 2 (M2): MPI + OpenMP (ciclo completo j != i, sem Allreduce de acelerações)
 Cada rank fica com uma fatia contígua de átomos [start, start+count), calcula todas as
 interações j != i (2x mais pares que M1, sem data races) e troca apenas as posições r
 com MPI_Allgatherv. Redução MPI apenas de escalares (Epot, psum, vx2/vy2/vz2/kin).
*/
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>
#include <time.h>
#include <mpi.h>
#ifdef _OPENMP
#include <omp.h>
#endif

int N;
double sigma = 1.;
double epsilon = 1.;
double m = 1.;
double kB = 1.;
double NA = 6.022140857e23;
double kBSI = 1.38064852e-23;
double L;
double Tinit;

const int MAXPART = 100001;
double r[MAXPART][3];
double v[MAXPART][3];
double a[MAXPART][3];
double Epot;

int mpi_rank = 0;
int mpi_size = 1;
int my_start = 0;
int my_count = 0;
int *recvcounts = NULL;
int *displs = NULL;

double t_calc_total = 0.0;
double t_comm_total = 0.0;

char atype[10];

void initialize();
double VelocityVerlet(double dt, int iter, FILE *fp);
void computeAccelerations();
double gaussdist();
void initializeVelocities();
void computeLocalKinematics(double *mvs_out, double *ke_out);
double wallTime();

int main(int argc, char *argv[])
{
    // total_s inclui o MPI_Init, tal como o total da versão CUDA inclui a criação do contexto
    const double tStart = wallTime();

    int provided = 0;
    MPI_Init_thread(&argc, &argv, MPI_THREAD_FUNNELED, &provided);
    MPI_Comm_rank(MPI_COMM_WORLD, &mpi_rank);
    MPI_Comm_size(MPI_COMM_WORLD, &mpi_size);
    const double initTime = wallTime() - tStart;

    int i;
    int NumTime = 200;
    double dt = 0., Vol = 0., Temp, Press, Pavg, Tavg, rho = 0.;
    double VolFac = 0., TempFac = 0., PressFac = 0., timefac = 0.;
    double KE, PE, mvs, gc, Z;
    char prefix[1000], tfn[1000], ofn[1000], afn[1000];
    FILE *tfp = NULL, *ofp = NULL, *afp = NULL;
    int err = 0;

    if (mpi_rank == 0) {
        printf("\n  !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n");
        printf("                  WELCOME TO WILLY P CHEM MD!\n");
        printf("  !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n");
        printf("\n  ENTER A TITLE FOR YOUR CALCULATION!\n");
        if (scanf("%999s", prefix) != 1) { err = 1; }
        strcpy(tfn, prefix); strcat(tfn, "_traj.xyz");
        strcpy(ofn, prefix); strcat(ofn, "_output.txt");
        strcpy(afn, prefix); strcat(afn, "_average.txt");

        if (!err && scanf("%9s", atype) != 1) { err = 1; }

        if (!err) {
            if (strcmp(atype, "He") == 0) {
                VolFac = 1.8399744000000005e-29; PressFac = 8152287.336171632;
                TempFac = 10.864459551225972;    timefac = 1.7572698825166272e-12;
            } else if (strcmp(atype, "Ne") == 0) {
                VolFac = 2.0570823999999997e-29; PressFac = 27223022.27659913;
                TempFac = 40.560648991243625;    timefac = 2.1192341945685407e-12;
            } else if (strcmp(atype, "Ar") == 0) {
                VolFac = 3.7949992920124995e-29; PressFac = 51695201.06691862;
                TempFac = 142.0950000000000;     timefac = 2.09618e-12;
            } else if (strcmp(atype, "Kr") == 0) {
                VolFac = 4.5882712000000004e-29; PressFac = 59935428.40275003;
                TempFac = 199.1817584391428;     timefac = 8.051563913585078e-13;
            } else if (strcmp(atype, "Xe") == 0) {
                VolFac = 5.4872e-29;             PressFac = 70527773.72794868;
                TempFac = 280.30305642163006;    timefac = 9.018957925790732e-13;
            } else {
                VolFac = 3.7949992920124995e-29; PressFac = 51695201.06691862;
                TempFac = 142.0950000000000;     timefac = 2.09618e-12;
                strcpy(atype, "Ar");
            }
            if (scanf("%lf", &Tinit) != 1 || Tinit < 0.) err = 1;
            Tinit /= TempFac;
        }
        if (!err && scanf("%lf", &rho) != 1) err = 1;
        if (!err) {
            N = 5000;
            if (argc > 1) {
                char *end;
                const long nArg = strtol(argv[1], &end, 10);
                if (end == argv[1] || *end != '\0' || nArg < 2 || nArg >= MAXPART) err = 1;
                else N = (int)nArg;
            }
        }
        if (!err) {
            Vol = N / (rho * NA);
            Vol /= VolFac;
            if (Vol < N) err = 1;
            else {
                L = pow(Vol, (1. / 3));
                tfp = fopen(tfn, "w");
                ofp = fopen(ofn, "w");
                afp = fopen(afn, "w");
                if (strcmp(atype, "He") == 0) {
                    dt = 0.2e-14 / timefac; NumTime = 50000;
                } else {
                    dt = 0.5e-14 / timefac; NumTime = 200;
                }
                srand(1);
                initialize();
            }
        }
    }

    MPI_Bcast(&err, 1, MPI_INT, 0, MPI_COMM_WORLD);
    if (err) {
        MPI_Finalize();
        return 1;
    }

    MPI_Bcast(&N, 1, MPI_INT, 0, MPI_COMM_WORLD);
    MPI_Bcast(&NumTime, 1, MPI_INT, 0, MPI_COMM_WORLD);
    MPI_Bcast(&L, 1, MPI_DOUBLE, 0, MPI_COMM_WORLD);
    MPI_Bcast(&dt, 1, MPI_DOUBLE, 0, MPI_COMM_WORLD);
    MPI_Bcast(&Tinit, 1, MPI_DOUBLE, 0, MPI_COMM_WORLD);
    MPI_Bcast(&r[0][0], 3 * N, MPI_DOUBLE, 0, MPI_COMM_WORLD);
    MPI_Bcast(&v[0][0], 3 * N, MPI_DOUBLE, 0, MPI_COMM_WORLD);

    // Partição contígua de átomos por rank para MPI_Allgatherv
    recvcounts = (int *)malloc(mpi_size * sizeof(int));
    displs = (int *)malloc(mpi_size * sizeof(int));
    int base = N / mpi_size;
    int rem = N % mpi_size;
    int offset = 0;
    for (int k = 0; k < mpi_size; k++) {
        int cnt = base + (k < rem ? 1 : 0);
        recvcounts[k] = 3 * cnt;
        displs[k] = 3 * offset;
        if (k == mpi_rank) {
            my_start = offset;
            my_count = cnt;
        }
        offset += cnt;
    }

    t_calc_total = 0.0;
    t_comm_total = 0.0;

    computeAccelerations();

    Pavg = 0.;
    Tavg = 0.;
    if (mpi_rank == 0) {
        fprintf(tfp, "%i\n", N);
        fprintf(ofp, "  time (s)              T(t) (K)              P(t) (Pa)           Kinetic En. (n.u.)     Potential En. (n.u.) Total En. (n.u.)\n");
    }

    const double tLoop = wallTime();
    for (i = 0; i < NumTime + 1; i++) {
        Press = VelocityVerlet(dt, i + 1, tfp);
        computeLocalKinematics(&mvs, &KE);

        if (mpi_rank == 0) {
            Press *= PressFac;
            PE = Epot;
            Temp = m * mvs / (3 * kB) * TempFac;
            gc = NA * Press * (Vol * VolFac) / (N * Temp);
            Z = Press * (Vol * VolFac) / (N * kBSI * Temp);
            Tavg += Temp;
            Pavg += Press;
            fprintf(ofp, "  %8.4e  %20.8f  %20.8f %20.8f  %20.8f  %20.8f \n",
                    i * dt * timefac, Temp, Press, KE, PE, KE + PE);
        }
    }
    const double loopTime = wallTime() - tLoop;

    if (mpi_rank == 0) {
        int nthreads = 1;
#ifdef _OPENMP
        nthreads = omp_get_max_threads();
#endif
        Pavg /= NumTime;
        Tavg /= NumTime;
        Z = Pavg * (Vol * VolFac) / (N * kBSI * Tavg);
        gc = NA * Pavg * (Vol * VolFac) / (N * Tavg);

        fprintf(afp, "  Total Time (s)      T (K)               P (Pa)      PV/nT (J/(mol K))         Z           V (m^3)              N\n");
        fprintf(afp, " --------------   -----------        ---------------   --------------   ---------------   ------------   -----------\n");
        fprintf(afp, "  %8.4e  %15.5f       %15.5f     %10.5f       %10.5f        %10.5e         %i\n",
                i * dt * timefac, Tavg, Pavg, gc, Z, Vol * VolFac, N);

        printf("\n  AVERAGE TEMPERATURE (K):                 %15.5f\n", Tavg);
        printf("  AVERAGE PRESSURE  (Pa):                  %15.5f\n", Pavg);
        printf("  NUMBER OF PARTICLES (unitless):          %i\n", N);
        printf("  TIMING N=%i total_s=%.6f loop_s=%.6f\n", N, wallTime() - tStart, loopTime);
        printf("  MPI_BREAKDOWN ranks=%i threads=%i calc_s=%.6f comm_s=%.6f init_s=%.6f\n",
               mpi_size, nthreads, t_calc_total, t_comm_total, initTime);

        fclose(tfp);
        fclose(ofp);
        fclose(afp);
    }

    free(recvcounts);
    free(displs);
    MPI_Finalize();
    return 0;
}

double wallTime() {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec + 1e-9 * ts.tv_nsec;
}

void initialize() {
    int n = int(ceil(pow(N, 1.0 / 3)));
    double pos = L / n;
    int p = 0;
    for (int i = 0; i < n; i++)
        for (int j = 0; j < n; j++)
            for (int k = 0; k < n; k++) {
                if (p < N) {
                    r[p][0] = (i + 0.5) * pos;
                    r[p][1] = (j + 0.5) * pos;
                    r[p][2] = (k + 0.5) * pos;
                }
                p++;
            }
    initializeVelocities();
}

void computeLocalKinematics(double *mvs_out, double *ke_out) {
    double local[4] = {0., 0., 0., 0.}; // vx2, vy2, vz2, kin
    double vx2 = 0., vy2 = 0., vz2 = 0., kin = 0.;
    const int s = my_start;
    const int e = my_start + my_count;

    const double t0 = wallTime();
#pragma omp parallel for default(none) shared(v, m) firstprivate(s, e) \
        reduction(+:vx2, vy2, vz2, kin) schedule(static)
    for (int i = s; i < e; i++) {
        const double ux = v[i][0], uy = v[i][1], uz = v[i][2];
        vx2 += ux * ux;
        vy2 += uy * uy;
        vz2 += uz * uz;
        kin += m * (ux * ux + uy * uy + uz * uz) * 0.5;
    }
    const double t1 = wallTime();
    t_calc_total += (t1 - t0);

    local[0] = vx2; local[1] = vy2; local[2] = vz2; local[3] = kin;
    double global[4] = {0., 0., 0., 0.};
    MPI_Allreduce(local, global, 4, MPI_DOUBLE, MPI_SUM, MPI_COMM_WORLD);
    t_comm_total += (wallTime() - t1);

    *mvs_out = (global[0] + global[1] + global[2]) / N;
    *ke_out = global[3];
}

// M2: ciclo completo j != i para os átomos da fatia local [my_start, my_start+my_count)
void computeAccelerations() {
    const int n = N;
    const int s = my_start;
    const int e = my_start + my_count;
    double pot_local = 0.;
    double pot_global = 0.;

    const double t0 = wallTime();

#pragma omp parallel for default(none) shared(r, a) firstprivate(n, s, e) \
        reduction(+:pot_local) schedule(static)
    for (int i = s; i < e; i++) {
        const double xi = r[i][0], yi = r[i][1], zi = r[i][2];
        double axi = 0., ayi = 0., azi = 0., pot_i = 0.;

#pragma omp simd reduction(+:axi, ayi, azi, pot_i)
        for (int j = 0; j < n; j++) {
            if (j == i) continue;
            const double dx = xi - r[j][0];
            const double dy = yi - r[j][1];
            const double dz = zi - r[j][2];
            const double inv2 = 1.0 / (dx * dx + dy * dy + dz * dz);
            const double inv6 = inv2 * inv2 * inv2;
            const double f = 24.0 * inv6 * inv2 * (2.0 * inv6 - 1.0);

            axi += dx * f;
            ayi += dy * f;
            azi += dz * f;
            pot_i += inv6 * (inv6 - 1.0);
        }
        a[i][0] = axi;
        a[i][1] = ayi;
        a[i][2] = azi;
        pot_local += pot_i;
    }

    const double t1 = wallTime();
    t_calc_total += (t1 - t0);

    // Apenas 1 escalar reduzido (em vez de 3*N doubles)
    MPI_Allreduce(&pot_local, &pot_global, 1, MPI_DOUBLE, MPI_SUM, MPI_COMM_WORLD);
    t_comm_total += (wallTime() - t1);

    // Fator 4.0 (cada par é contado duas vezes: (i,j) e (j,i))
    Epot = 4.0 * epsilon * pot_global;
}

double VelocityVerlet(double dt, int iter, FILE *fp) {
    const int s = my_start;
    const int e = my_start + my_count;
    double psum_local = 0.;
    double psum_global = 0.;

    const double t0 = wallTime();
#pragma omp parallel for default(none) shared(r, v, a) firstprivate(dt, s, e) schedule(static)
    for (int i = s; i < e; i++) {
        for (int j = 0; j < 3; j++) {
            r[i][j] += v[i][j] * dt + 0.5 * a[i][j] * dt * dt;
            v[i][j] += 0.5 * a[i][j] * dt;
        }
    }
    const double t1 = wallTime();
    t_calc_total += (t1 - t0);

    // Troca apenas as posições atualizadas r com MPI_Allgatherv
    MPI_Allgatherv(MPI_IN_PLACE, 0, MPI_DATATYPE_NULL,
                   &r[0][0], recvcounts, displs, MPI_DOUBLE, MPI_COMM_WORLD);
    t_comm_total += (wallTime() - t1);

    computeAccelerations();

    const double t2 = wallTime();
#pragma omp parallel for default(none) shared(v, a, r, L, m) firstprivate(dt, s, e) \
        reduction(+:psum_local) schedule(static)
    for (int i = s; i < e; i++) {
        for (int j = 0; j < 3; j++) {
            v[i][j] += 0.5 * a[i][j] * dt;
            if (r[i][j] < 0.) {
                v[i][j] *= -1.;
                psum_local += 2 * m * fabs(v[i][j]) / dt;
            }
            if (r[i][j] >= L) {
                v[i][j] *= -1.;
                psum_local += 2 * m * fabs(v[i][j]) / dt;
            }
        }
    }
    const double t3 = wallTime();
    t_calc_total += (t3 - t2);

    MPI_Allreduce(&psum_local, &psum_global, 1, MPI_DOUBLE, MPI_SUM, MPI_COMM_WORLD);
    t_comm_total += (wallTime() - t3);

    return psum_global / (6 * L * L);
}

void initializeVelocities() {
    for (int i = 0; i < N; i++)
        for (int j = 0; j < 3; j++)
            v[i][j] = gaussdist();

    double vCM[3] = {0, 0, 0};
    for (int i = 0; i < N; i++)
        for (int j = 0; j < 3; j++)
            vCM[j] += m * v[i][j];
    for (int i = 0; i < 3; i++) vCM[i] /= N * m;

    for (int i = 0; i < N; i++)
        for (int j = 0; j < 3; j++)
            v[i][j] -= vCM[j];

    double vSqdSum = 0.;
    for (int i = 0; i < N; i++)
        for (int j = 0; j < 3; j++)
            vSqdSum += v[i][j] * v[i][j];

    double lambda = sqrt(3 * (N - 1) * Tinit / vSqdSum);
    for (int i = 0; i < N; i++)
        for (int j = 0; j < 3; j++)
            v[i][j] *= lambda;
}

double gaussdist() {
    static bool available = false;
    static double gset;
    double fac, rsq, v1, v2;
    if (!available) {
        do {
            v1 = 2.0 * rand() / double(RAND_MAX) - 1.0;
            v2 = 2.0 * rand() / double(RAND_MAX) - 1.0;
            rsq = v1 * v1 + v2 * v2;
        } while (rsq >= 1.0 || rsq == 0.0);
        fac = sqrt(-2.0 * log(rsq) / rsq);
        gset = v1 * fac;
        available = true;
        return v2 * fac;
    } else {
        available = false;
        return gset;
    }
}
