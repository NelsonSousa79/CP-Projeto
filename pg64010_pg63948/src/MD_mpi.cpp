/*
 MD_mpi.cpp - Fase 2 (M1): MPI + OpenMP (dados replicados, ciclo triangular cíclico)
 Baseado em src/MD.cpp da Fase 1.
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

// Number of particles
int N;

// Lennard-Jones parameters in natural units
double sigma = 1.;
double epsilon = 1.;
double m = 1.;
double kB = 1.;

double NA = 6.022140857e23;
double kBSI = 1.38064852e-23;  // m^2*kg/(s^2*K)

// Size of box in natural units
double L;

// Initial Temperature in Natural Units
double Tinit;

const int MAXPART = 100001;
// Position (replicated across all MPI ranks)
double r[MAXPART][3];
// Velocity (replicated across all MPI ranks)
double v[MAXPART][3];
// Global Acceleration (result of MPI_Allreduce)
double a[MAXPART][3];
// Local Acceleration buffer per MPI rank (reuses unused F array)
double F[MAXPART][3];
double Epot;

// MPI state and timing breakdown
int mpi_rank = 0;
int mpi_size = 1;
double t_calc_total = 0.0;
double t_comm_total = 0.0;
double t_merge_total = 0.0;  // parte de t_calc_total: soma dos buffers das threads
double t_integ_total = 0.0;  // integração (repetida em todos os ranks) e energia cinética

char atype[10];

void initialize();
double VelocityVerlet(double dt, int iter, FILE *fp);
void computeAccelerations();
double gaussdist();
void initializeVelocities();
double MeanSquaredVelocity();
double Kinetic();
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
        if (scanf("%999s", prefix) != 1) {
            fprintf(stderr, "ERROR reading prefix\n");
            err = 1;
        }
        strcpy(tfn, prefix); strcat(tfn, "_traj.xyz");
        strcpy(ofn, prefix); strcat(ofn, "_output.txt");
        strcpy(afn, prefix); strcat(afn, "_average.txt");

        if (!err) {
            printf("\n  !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n");
            printf("                  TITLE ENTERED AS '%s'\n", prefix);
            printf("  !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n");
            printf("\n  !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n");
            printf("  WHICH NOBLE GAS WOULD YOU LIKE TO SIMULATE? (DEFAULT IS ARGON)\n");
            printf("\n  FOR HELIUM,  TYPE 'He' THEN PRESS 'return' TO CONTINUE\n");
            printf("  FOR NEON,    TYPE 'Ne' THEN PRESS 'return' TO CONTINUE\n");
            printf("  FOR ARGON,   TYPE 'Ar' THEN PRESS 'return' TO CONTINUE\n");
            printf("  FOR KRYPTON, TYPE 'Kr' THEN PRESS 'return' TO CONTINUE\n");
            printf("  FOR XENON,   TYPE 'Xe' THEN PRESS 'return' TO CONTINUE\n");
            printf("  !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n");
            if (scanf("%9s", atype) != 1) {
                fprintf(stderr, "ERROR reading atom type\n");
                err = 1;
            }
        }

        if (!err) {
            if (strcmp(atype, "He") == 0) {
                VolFac = 1.8399744000000005e-29;
                PressFac = 8152287.336171632;
                TempFac = 10.864459551225972;
                timefac = 1.7572698825166272e-12;
            } else if (strcmp(atype, "Ne") == 0) {
                VolFac = 2.0570823999999997e-29;
                PressFac = 27223022.27659913;
                TempFac = 40.560648991243625;
                timefac = 2.1192341945685407e-12;
            } else if (strcmp(atype, "Ar") == 0) {
                VolFac = 3.7949992920124995e-29;
                PressFac = 51695201.06691862;
                TempFac = 142.0950000000000;
                timefac = 2.09618e-12;
            } else if (strcmp(atype, "Kr") == 0) {
                VolFac = 4.5882712000000004e-29;
                PressFac = 59935428.40275003;
                TempFac = 199.1817584391428;
                timefac = 8.051563913585078e-13;
            } else if (strcmp(atype, "Xe") == 0) {
                VolFac = 5.4872e-29;
                PressFac = 70527773.72794868;
                TempFac = 280.30305642163006;
                timefac = 9.018957925790732e-13;
            } else {
                VolFac = 3.7949992920124995e-29;
                PressFac = 51695201.06691862;
                TempFac = 142.0950000000000;
                timefac = 2.09618e-12;
                strcpy(atype, "Ar");
            }
            printf("\n  !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n");
            printf("\n                     YOU ARE SIMULATING %s GAS! \n", atype);
            printf("\n  !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n");
            printf("\n  !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n");
            printf("\n  YOU WILL NOW ENTER A FEW SIMULATION PARAMETERS\n");
            printf("  !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n");
            printf("\n\n  ENTER THE INTIAL TEMPERATURE OF YOUR GAS IN KELVIN\n");
            if (scanf("%lf", &Tinit) != 1 || Tinit < 0.) {
                printf("\n  !!!!! ABSOLUTE TEMPERATURE MUST BE A POSITIVE NUMBER!  PLEASE TRY AGAIN WITH A POSITIVE TEMPERATURE!!!\n");
                err = 1;
            }
            Tinit /= TempFac;
        }

        if (!err) {
            printf("\n\n  ENTER THE NUMBER DENSITY IN moles/m^3\n");
            printf("  FOR REFERENCE, NUMBER DENSITY OF AN IDEAL GAS AT STP IS ABOUT 40 moles/m^3\n");
            printf("  NUMBER DENSITY OF LIQUID ARGON AT 1 ATM AND 87 K IS ABOUT 35000 moles/m^3\n");
            if (scanf("%lf", &rho) != 1) {
                fprintf(stderr, "ERROR reading density\n");
                err = 1;
            }
        }

        if (!err) {
#ifndef N_PARTICLES
            N = 5000;
#else
            N = N_PARTICLES;
#endif
            if (argc > 1) {
                char *end;
                const long nArg = strtol(argv[1], &end, 10);
                if (end == argv[1] || *end != '\0' || nArg < 2 || nArg >= MAXPART) {
                    fprintf(stderr, "\n  INVALID NUMBER OF PARTICLES '%s' (2 TO %i)\n", argv[1], MAXPART - 1);
                    err = 1;
                } else {
                    N = (int)nArg;
                }
            }
        }

        if (!err) {
            Vol = N / (rho * NA);
            Vol /= VolFac;
            if (Vol < N) {
                printf("\n\n\n  YOUR DENSITY IS VERY HIGH!\n\n");
                err = 1;
            } else {
                L = pow(Vol, (1. / 3));
                tfp = fopen(tfn, "w");
                ofp = fopen(ofn, "w");
                afp = fopen(afn, "w");

                if (strcmp(atype, "He") == 0) {
                    dt = 0.2e-14 / timefac;
                    NumTime = 50000;
                } else {
                    dt = 0.5e-14 / timefac;
                    NumTime = 200;
                }

                // Rank 0 initializes lattice positions and random Gaussian velocities
                // Reset rand() seed to default (1) in case MPI_Init_thread touched it
                srand(1);
                initialize();
            }
        }
    }

    // Abort cleanly on all ranks if rank 0 encountered an input error
    MPI_Bcast(&err, 1, MPI_INT, 0, MPI_COMM_WORLD);
    if (err) {
        MPI_Finalize();
        return 1;
    }

    // Broadcast simulation parameters from rank 0 to all ranks
    MPI_Bcast(&N, 1, MPI_INT, 0, MPI_COMM_WORLD);
    MPI_Bcast(&NumTime, 1, MPI_INT, 0, MPI_COMM_WORLD);
    MPI_Bcast(&L, 1, MPI_DOUBLE, 0, MPI_COMM_WORLD);
    MPI_Bcast(&dt, 1, MPI_DOUBLE, 0, MPI_COMM_WORLD);
    MPI_Bcast(&Tinit, 1, MPI_DOUBLE, 0, MPI_COMM_WORLD);

    // Broadcast initial positions r and velocities v (replicated data)
    MPI_Bcast(&r[0][0], 3 * N, MPI_DOUBLE, 0, MPI_COMM_WORLD);
    MPI_Bcast(&v[0][0], 3 * N, MPI_DOUBLE, 0, MPI_COMM_WORLD);

    // Reset breakdown timers after broadcast/init
    t_calc_total = 0.0;
    t_comm_total = 0.0;
    t_merge_total = 0.0;
    t_integ_total = 0.0;

    // Initial acceleration calculation
    computeAccelerations();

    Pavg = 0.;
    Tavg = 0.;
    int tenp = (int)floor(NumTime / 10);

    if (mpi_rank == 0) {
        fprintf(tfp, "%i\n", N);
        fprintf(ofp, "  time (s)              T(t) (K)              P(t) (Pa)           Kinetic En. (n.u.)     Potential En. (n.u.) Total En. (n.u.)\n");
        printf("  PERCENTAGE OF CALCULATION COMPLETE:\n  [");
    }

    const double tLoop = wallTime();
    for (i = 0; i < NumTime + 1; i++) {
        if (mpi_rank == 0) {
            if (i == tenp) printf(" 10 |");
            else if (i == 2 * tenp) printf(" 20 |");
            else if (i == 3 * tenp) printf(" 30 |");
            else if (i == 4 * tenp) printf(" 40 |");
            else if (i == 5 * tenp) printf(" 50 |");
            else if (i == 6 * tenp) printf(" 60 |");
            else if (i == 7 * tenp) printf(" 70 |");
            else if (i == 8 * tenp) printf(" 80 |");
            else if (i == 9 * tenp) printf(" 90 |");
            else if (i == 10 * tenp) printf(" 100 ]\n");
            fflush(stdout);
        }

        Press = VelocityVerlet(dt, i + 1, tfp);

        if (mpi_rank == 0) {
            Press *= PressFac;
            const double tKin = wallTime();
            mvs = MeanSquaredVelocity();
            KE = Kinetic();
            t_integ_total += wallTime() - tKin;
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

        printf("\n  TO ANIMATE YOUR SIMULATION, OPEN THE FILE \n  '%s' WITH VMD AFTER THE SIMULATION COMPLETES\n", tfn);
        printf("\n  TO ANALYZE INSTANTANEOUS DATA ABOUT YOUR MOLECULE, OPEN THE FILE \n  '%s' WITH YOUR FAVORITE TEXT EDITOR OR IMPORT THE DATA INTO EXCEL\n", ofn);
        printf("\n  THE FOLLOWING THERMODYNAMIC AVERAGES WILL BE COMPUTED AND WRITTEN TO THE FILE  \n  '%s':\n", afn);
        printf("\n  AVERAGE TEMPERATURE (K):                 %15.5f\n", Tavg);
        printf("\n  AVERAGE PRESSURE  (Pa):                  %15.5f\n", Pavg);
        printf("\n  PV/nT (J * mol^-1 K^-1):                 %15.5f\n", gc);
        printf("\n  PERCENT ERROR of pV/nT AND GAS CONSTANT: %15.5f\n", 100 * fabs(gc - 8.3144598) / 8.3144598);
        printf("\n  THE COMPRESSIBILITY (unitless):          %15.5f \n", Z);
        printf("\n  TOTAL VOLUME (m^3):                      %10.5e \n", Vol * VolFac);
        printf("\n  NUMBER OF PARTICLES (unitless):          %i \n", N);

        fclose(tfp);
        fclose(ofp);
        fclose(afp);

        printf("\n  TIMING N=%i total_s=%.6f loop_s=%.6f\n", N, wallTime() - tStart, loopTime);
        printf("  MPI_BREAKDOWN ranks=%i threads=%i calc_s=%.6f comm_s=%.6f init_s=%.6f merge_s=%.6f integ_s=%.6f\n",
               mpi_size, nthreads, t_calc_total, t_comm_total, initTime, t_merge_total, t_integ_total);
    }

    MPI_Finalize();
    return 0;
}

double wallTime() {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec + 1e-9 * ts.tv_nsec;
}

void initialize() {
    int n, p, i, j, k;
    double pos;

    n = int(ceil(pow(N, 1.0 / 3)));
    pos = L / n;
    p = 0;
    for (i = 0; i < n; i++) {
        for (j = 0; j < n; j++) {
            for (k = 0; k < n; k++) {
                if (p < N) {
                    r[p][0] = (i + 0.5) * pos;
                    r[p][1] = (j + 0.5) * pos;
                    r[p][2] = (k + 0.5) * pos;
                }
                p++;
            }
        }
    }
    initializeVelocities();
}

double MeanSquaredVelocity() {
    double vx2 = 0., vy2 = 0., vz2 = 0.;
#pragma omp parallel for default(none) shared(v, N) reduction(+:vx2, vy2, vz2) schedule(static)
    for (int i = 0; i < N; i++) {
        vx2 += v[i][0] * v[i][0];
        vy2 += v[i][1] * v[i][1];
        vz2 += v[i][2] * v[i][2];
    }
    return (vx2 + vy2 + vz2) / N;
}

double Kinetic() {
    double kin = 0.;
#pragma omp parallel for default(none) shared(v, N, m) reduction(+:kin) schedule(static)
    for (int i = 0; i < N; i++) {
        double v2 = v[i][0] * v[i][0] + v[i][1] * v[i][1] + v[i][2] * v[i][2];
        kin += m * v2 / 2.;
    }
    return kin;
}

// M1: Ciclo triangular i<j distribuído ciclicamente entre processos MPI (i % size == rank)
// com buffers privados por thread (sem depender de array-reduction do compilador)
// e MPI_Allreduce no final.
void computeAccelerations() {
    const int n = N;
    const int rank = mpi_rank;
    const int size = mpi_size;
    double pot_local = 0.;
    double pot_global = 0.;
    double *af = &F[0][0];

    static double *thread_bufs = NULL;
    static int alloc_threads = 0;
    static int alloc_n = 0;

    int max_threads = 1;
#ifdef _OPENMP
    max_threads = omp_get_max_threads();
#endif
    if (thread_bufs == NULL || alloc_threads != max_threads || alloc_n < n) {
        free(thread_bufs);
        thread_bufs = (double *)malloc((size_t)max_threads * 3 * n * sizeof(double));
        alloc_threads = max_threads;
        alloc_n = n;
    }

    const double t0 = wallTime();
    double tMerge = t0;

#pragma omp parallel default(none) shared(r, thread_bufs, af, tMerge) firstprivate(n, rank, size, max_threads) \
        reduction(+:pot_local)
    {
        int tid = 0;
#ifdef _OPENMP
        tid = omp_get_thread_num();
        const int nt = omp_get_num_threads();
#else
        const int nt = 1;
#endif
        double *my_a = thread_bufs + (size_t)tid * 3 * n;
        memset(my_a, 0, (size_t)3 * n * sizeof(double));

#pragma omp for schedule(dynamic, 16)
        for (int i = 0; i < n - 1; i++) {
            if (i % size != rank) continue;
            const double xi = r[i][0], yi = r[i][1], zi = r[i][2];
            double axi = 0., ayi = 0., azi = 0., pot_i = 0.;

#pragma omp simd reduction(+:axi, ayi, azi, pot_i)
            for (int j = i + 1; j < n; j++) {
                const double dx = xi - r[j][0];
                const double dy = yi - r[j][1];
                const double dz = zi - r[j][2];
                const double inv2 = 1.0 / (dx * dx + dy * dy + dz * dz);
                const double inv6 = inv2 * inv2 * inv2;
                const double f = 24.0 * inv6 * inv2 * (2.0 * inv6 - 1.0);

                axi += dx * f;  ayi += dy * f;  azi += dz * f;
                my_a[3 * j]     -= dx * f;
                my_a[3 * j + 1] -= dy * f;
                my_a[3 * j + 2] -= dz * f;

                pot_i += inv6 * (inv6 - 1.0);
            }
            my_a[3 * i]     += axi;
            my_a[3 * i + 1] += ayi;
            my_a[3 * i + 2] += azi;
            pot_local += pot_i;
        }

        // Todas as threads já acabaram os pares (barreira implícita do omp for)
#pragma omp master
        tMerge = wallTime();

        // Redução paralela determinística dos buffers privados das threads em af
#pragma omp for schedule(static)
        for (int idx = 0; idx < 3 * n; idx++) {
            double s = 0.0;
            for (int t = 0; t < nt; t++) {
                s += thread_bufs[(size_t)t * 3 * n + idx];
            }
            af[idx] = s;
        }
    }

    const double t1 = wallTime();
    t_calc_total += (t1 - t0);
    t_merge_total += (t1 - tMerge);

    // Soma as acelerações parciais (3*N doubles) e a energia potencial entre todos os ranks
    MPI_Allreduce(af, &a[0][0], 3 * n, MPI_DOUBLE, MPI_SUM, MPI_COMM_WORLD);
    MPI_Allreduce(&pot_local, &pot_global, 1, MPI_DOUBLE, MPI_SUM, MPI_COMM_WORLD);

    const double t2 = wallTime();
    t_comm_total += (t2 - t1);

    Epot = 8.0 * epsilon * pot_global;
}

double VelocityVerlet(double dt, int iter, FILE *fp) {
    double psum = 0.;

    const double t0 = wallTime();
#pragma omp parallel for default(none) shared(r, v, a, N) firstprivate(dt) schedule(static)
    for (int i = 0; i < N; i++) {
        for (int j = 0; j < 3; j++) {
            r[i][j] += v[i][j] * dt + 0.5 * a[i][j] * dt * dt;
            v[i][j] += 0.5 * a[i][j] * dt;
        }
    }

    const double t1 = wallTime();

    computeAccelerations();

    const double t2 = wallTime();
#pragma omp parallel for default(none) shared(v, a, r, N, L, m) firstprivate(dt) \
        reduction(+:psum) schedule(static)
    for (int i = 0; i < N; i++) {
        for (int j = 0; j < 3; j++) {
            v[i][j] += 0.5 * a[i][j] * dt;
            if (r[i][j] < 0.) {
                v[i][j] *= -1.;
                psum += 2 * m * fabs(v[i][j]) / dt;
            }
            if (r[i][j] >= L) {
                v[i][j] *= -1.;
                psum += 2 * m * fabs(v[i][j]) / dt;
            }
        }
    }

    t_integ_total += (t1 - t0) + (wallTime() - t2);

    return psum / (6 * L * L);
}

void initializeVelocities() {
    int i, j;
    for (i = 0; i < N; i++)
        for (j = 0; j < 3; j++)
            v[i][j] = gaussdist();

    double vCM[3] = {0, 0, 0};
    for (i = 0; i < N; i++)
        for (j = 0; j < 3; j++)
            vCM[j] += m * v[i][j];

    for (i = 0; i < 3; i++) vCM[i] /= N * m;

    for (i = 0; i < N; i++)
        for (j = 0; j < 3; j++)
            v[i][j] -= vCM[j];

    double vSqdSum = 0.;
    for (i = 0; i < N; i++)
        for (j = 0; j < 3; j++)
            vSqdSum += v[i][j] * v[i][j];

    double lambda = sqrt(3 * (N - 1) * Tinit / vSqdSum);
    for (i = 0; i < N; i++)
        for (j = 0; j < 3; j++)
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
