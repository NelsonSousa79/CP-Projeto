/*
 MD.c - a simple molecular dynamics program for simulating real gas properties of Lennard-Jones particles.
 
 Copyright (C) 2016  Jonathan J. Foley IV, Chelsea Sweet, Oyewumi Akinfenwa
 
 This program is free software: you can redistribute it and/or modify
 it under the terms of the GNU General Public License as published by
 the Free Software Foundation, either version 3 of the License, or
 (at your option) any later version.
 
 This program is distributed in the hope that it will be useful,
 but WITHOUT ANY WARRANTY; without even the implied warranty of
 MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 GNU General Public License for more details.
 
 You should have received a copy of the GNU General Public License
 along with this program.  If not, see <http://www.gnu.org/licenses/>.
 
 Electronic Contact:  foleyj10@wpunj.edu
 Mail Contact:   Prof. Jonathan Foley
 Department of Chemistry, William Paterson University
 300 Pompton Road
 Wayne NJ 07470
 
 */
#include<stdio.h>
#include<stdlib.h>
#include<math.h>
#include<string.h>
#include<time.h>
#include<cuda_runtime.h>

//  Versions, each one adding a single change to the previous:
//    1 (G1)  one thread per atom, AoS layout, thrust::reduce
//    2       + SoA layout
//    3       + blocks of atoms loaded into shared memory
//    4 (G2)  + own reduction: tree in shared memory, one partial sum per block
#ifndef VARIANT
#define VARIANT 4
#endif

//  Threads per block
#ifndef BS
#define BS 256
#endif

#if VARIANT < 1 || VARIANT > 4
#error "VARIANT must be 1, 2, 3 or 4"
#endif
#if BS < 32 || BS > 1024 || (BS & (BS-1)) != 0
#error "BS must be a power of two between 32 and 1024"
#endif

#if VARIANT < 4
#include<thrust/reduce.h>
#include<thrust/device_ptr.h>
#endif

//  Position of coordinate k (0..2) of atom i in the device vectors of n atoms
#if VARIANT == 1
#define IX(i,k) (3*(i) + (k))
#else
#define IX(i,k) ((k)*n + (i))
#endif


// Number of particles
int N;

//  Lennard-Jones parameters in natural units!
double sigma = 1.;
double epsilon = 1.;
double m = 1.;
double kB = 1.;

double NA = 6.022140857e23;
double kBSI = 1.38064852e-23;  // m^2*kg/(s^2*K)

//  Size of box, which will be specified in natural units
double L;

//  Initial Temperature in Natural Units
double Tinit;  //2;
//  Vectors!
//
const int MAXPART=100001;
//  Position
double r[MAXPART][3];
//  Velocity
double v[MAXPART][3];
//  Acceleration
double a[MAXPART][3];
//  Force
double F[MAXPART][3];
double Epot;

//  Device copies: positions, velocities, accelerations and per-atom contributions
//  to the potential energy, velocity squared and wall pressure
double *d_r, *d_v, *d_a, *d_pot, *d_v2, *d_ps;
//  Partial sums of d_pot, d_v2 and d_ps, 3 per thread block (VARIANT 4)
double *d_part;
//  Sum of velocity squared, updated by VelocityVerlet
double v2Sum;

//  Time spent creating the CUDA context and allocating/sending the initial data
double ctxTime, sendTime;
//  Time per phase, only measured with -DGPU_PROFILE (it waits for every kernel)
double forcesTime, integTime, reduceTime;

//  CUDA errors are silent: stop with the location of the first one
#define CUDA_CHECK(call) cudaCheck((call), __LINE__)
static void cudaCheck(cudaError_t e, int line) {
    if (e != cudaSuccess) {
        fprintf(stderr, "\n  CUDA ERROR (LINE %i): %s\n", line, cudaGetErrorString(e));
        exit(1);
    }
}

//  Wall-clock time in seconds
double wallTime();

//  Adds to 'acc' the time since t0, after waiting for the pending kernels
static void addPhase(double &acc, double t0) {
#ifdef GPU_PROFILE
    CUDA_CHECK(cudaDeviceSynchronize());
    acc += wallTime() - t0;
#endif
}

//  Number of thread blocks for n atoms
static int gridSize(int n) { return (n + BS - 1) / BS; }

//  Sends a host vector to the device, in the layout given by IX
static void sendVector(double *dst, const double (*src)[3], int n) {
    double *tmp = (double *) malloc(3 * n * sizeof(double));
    if (tmp == NULL) { fprintf(stderr, "\n  OUT OF MEMORY\n"); exit(1); }
    for (int i = 0; i < n; i++)
        for (int k = 0; k < 3; k++) tmp[IX(i,k)] = src[i][k];
    CUDA_CHECK(cudaMemcpy(dst, tmp, 3 * n * sizeof(double), cudaMemcpyHostToDevice));
    free(tmp);
}

//  Allocates device memory and sends the initial positions and velocities
void gpuInit() {
    const size_t vec = 3 * N * sizeof(double);
    const double t0 = wallTime();
    CUDA_CHECK(cudaFree(NULL));    // the first call creates the context
    const double t1 = wallTime();
    CUDA_CHECK(cudaMalloc(&d_r, vec));
    CUDA_CHECK(cudaMalloc(&d_v, vec));
    CUDA_CHECK(cudaMalloc(&d_a, vec));
    CUDA_CHECK(cudaMalloc(&d_pot, N * sizeof(double)));
    CUDA_CHECK(cudaMalloc(&d_v2,  N * sizeof(double)));
    CUDA_CHECK(cudaMalloc(&d_ps,  N * sizeof(double)));
    CUDA_CHECK(cudaMalloc(&d_part, 3 * gridSize(N) * sizeof(double)));
    sendVector(d_r, r, N);
    sendVector(d_v, v, N);
    ctxTime  = t1 - t0;
    sendTime = wallTime() - t1;
}

// atom type
char atype[10];
//  Function prototypes
//  initialize positions on simple cubic lattice, also calls function to initialize velocities
void initialize();  
//  update positions and velocities using Velocity Verlet algorithm 
//  print particle coordinates to file for rendering via VMD or other animation software
//  return 'instantaneous pressure'
double VelocityVerlet(double dt, int iter, FILE *fp);  
//  Compute Force using F = -dV/dr
//  solve F = ma for use in Velocity Verlet
void computeAccelerations();
//  Numerical Recipes function for generation gaussian distribution
double gaussdist();
//  Initialize velocities according to user-supplied initial Temperature (Tinit)
void initializeVelocities();
//  Compute mean squared velocity from particle velocities
double MeanSquaredVelocity();
//  Compute total kinetic energy from particle mass and velocities
double Kinetic();

int main(int argc, char *argv[])
{
    const double tStart = wallTime();
    
    //  variable delcarations
    int i;
    double dt, Vol, Temp, Press, Pavg, Tavg, rho;
    double VolFac, TempFac, PressFac, timefac;
    double KE, PE, mvs, gc, Z;
    char trash[10000], prefix[1000], tfn[1000], ofn[1000], afn[1000];
    FILE *infp, *tfp, *ofp, *afp;
    
    
    printf("\n  !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n");
    printf("                  WELCOME TO WILLY P CHEM MD!\n");
    printf("  !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n");
    printf("\n  ENTER A TITLE FOR YOUR CALCULATION!\n");
    scanf("%s",prefix);
    strcpy(tfn,prefix);
    strcat(tfn,"_traj.xyz");
    strcpy(ofn,prefix);
    strcat(ofn,"_output.txt");
    strcpy(afn,prefix);
    strcat(afn,"_average.txt");
    
    printf("\n  !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n");
    printf("                  TITLE ENTERED AS '%s'\n",prefix);
    printf("  !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n");
    
    /*     Table of values for Argon relating natural units to SI units:
     *     These are derived from Lennard-Jones parameters from the article
     *     "Liquid argon: Monte carlo and molecular dynamics calculations"
     *     J.A. Barker , R.A. Fisher & R.O. Watts
     *     Mol. Phys., Vol. 21, 657-673 (1971)
     *
     *     mass:     6.633e-26 kg          = one natural unit of mass for argon, by definition
     *     energy:   1.96183e-21 J      = one natural unit of energy for argon, directly from L-J parameters
     *     length:   3.3605e-10  m         = one natural unit of length for argon, directly from L-J parameters
     *     volume:   3.79499-29 m^3        = one natural unit of volume for argon, by length^3
     *     time:     1.951e-12 s           = one natural unit of time for argon, by length*sqrt(mass/energy)
     ***************************************************************************************/
    
    //  !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!
    //  Edit these factors to be computed in terms of basic properties in natural units of
    //  the gas being simulated
    
    
    printf("\n  !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n");
    printf("  WHICH NOBLE GAS WOULD YOU LIKE TO SIMULATE? (DEFAULT IS ARGON)\n");
    printf("\n  FOR HELIUM,  TYPE 'He' THEN PRESS 'return' TO CONTINUE\n");
    printf("  FOR NEON,    TYPE 'Ne' THEN PRESS 'return' TO CONTINUE\n");
    printf("  FOR ARGON,   TYPE 'Ar' THEN PRESS 'return' TO CONTINUE\n");
    printf("  FOR KRYPTON, TYPE 'Kr' THEN PRESS 'return' TO CONTINUE\n");
    printf("  FOR XENON,   TYPE 'Xe' THEN PRESS 'return' TO CONTINUE\n");
    printf("  !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n");
    scanf("%s",atype);
    
    if (strcmp(atype,"He")==0) {
        
        VolFac = 1.8399744000000005e-29;
        PressFac = 8152287.336171632;
        TempFac = 10.864459551225972;
        timefac = 1.7572698825166272e-12;
        
    }
    else if (strcmp(atype,"Ne")==0) {
        
        VolFac = 2.0570823999999997e-29;
        PressFac = 27223022.27659913;
        TempFac = 40.560648991243625;
        timefac = 2.1192341945685407e-12;
        
    }
    else if (strcmp(atype,"Ar")==0) {
        
        VolFac = 3.7949992920124995e-29;
        PressFac = 51695201.06691862;
        TempFac = 142.0950000000000;
        timefac = 2.09618e-12;
        //strcpy(atype,"Ar");
        
    }
    else if (strcmp(atype,"Kr")==0) {
        
        VolFac = 4.5882712000000004e-29;
        PressFac = 59935428.40275003;
        TempFac = 199.1817584391428;
        timefac = 8.051563913585078e-13;
        
    }
    else if (strcmp(atype,"Xe")==0) {
        
        VolFac = 5.4872e-29;
        PressFac = 70527773.72794868;
        TempFac = 280.30305642163006;
        timefac = 9.018957925790732e-13;
        
    }
    else {
        
        VolFac = 3.7949992920124995e-29;
        PressFac = 51695201.06691862;
        TempFac = 142.0950000000000;
        timefac = 2.09618e-12;
        strcpy(atype,"Ar");
        
    }
    printf("\n  !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n");
    printf("\n                     YOU ARE SIMULATING %s GAS! \n",atype);
    printf("\n  !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n");
    
    printf("\n  !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n");
    printf("\n  YOU WILL NOW ENTER A FEW SIMULATION PARAMETERS\n");
    printf("  !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!\n");
    printf("\n\n  ENTER THE INTIAL TEMPERATURE OF YOUR GAS IN KELVIN\n");
    scanf("%lf",&Tinit);
    // Make sure temperature is a positive number!
    if (Tinit<0.) {
        printf("\n  !!!!! ABSOLUTE TEMPERATURE MUST BE A POSITIVE NUMBER!  PLEASE TRY AGAIN WITH A POSITIVE TEMPERATURE!!!\n");
        exit(0);
    }
    // Convert initial temperature from kelvin to natural units
    Tinit /= TempFac;
    
    
    printf("\n\n  ENTER THE NUMBER DENSITY IN moles/m^3\n");
    printf("  FOR REFERENCE, NUMBER DENSITY OF AN IDEAL GAS AT STP IS ABOUT 40 moles/m^3\n");
    printf("  NUMBER DENSITY OF LIQUID ARGON AT 1 ATM AND 87 K IS ABOUT 35000 moles/m^3\n");
    
    scanf("%lf",&rho);
    
#ifndef N_PARTICLES
    N = 5000;
#else
    N = N_PARTICLES;
#endif
    //  Optional argument: number of particles (./md 20000 < inputdata.txt)
    if (argc > 1) {
        char *end;
        const long nArg = strtol(argv[1], &end, 10);
        if (end == argv[1] || *end != '\0' || nArg < 2 || nArg >= MAXPART) {
            fprintf(stderr, "\n  INVALID NUMBER OF PARTICLES '%s' (2 TO %i)\n", argv[1], MAXPART-1);
            exit(1);
        }
        N = (int) nArg;
    }
    Vol = N/(rho*NA);
    
    Vol /= VolFac;
    
    //  Limiting N to MAXPART for practical reasons
    if (N>=MAXPART) {
        
        printf("\n\n\n  MAXIMUM NUMBER OF PARTICLES IS %i\n\n  PLEASE ADJUST YOUR INPUT FILE ACCORDINGLY \n\n", MAXPART-1);
        exit(1);
        
    }
    //  Check to see if the volume makes sense - is it too small?
    //  Remember VDW radius of the particles is 1 natural unit of length
    //  and volume = L*L*L, so if V = N*L*L*L = N, then all the particles
    //  will be initialized with an interparticle separation equal to 2xVDW radius
    if (Vol<N) {
        
        printf("\n\n\n  YOUR DENSITY IS VERY HIGH!\n\n");
        printf("  THE NUMBER OF PARTICLES IS %i AND THE AVAILABLE VOLUME IS %f NATURAL UNITS\n",N,Vol);
        printf("  SIMULATIONS WITH DENSITY GREATER THAN 1 PARTCICLE/(1 Natural Unit of Volume) MAY DIVERGE\n");
        printf("  PLEASE ADJUST YOUR INPUT FILE ACCORDINGLY AND RETRY\n\n");
        exit(0);
    }
    // Vol = L*L*L;
    // Length of the box in natural units:
    L = pow(Vol,(1./3));
    
    //  Files that we can write different quantities to
    tfp = fopen(tfn,"w");     //  The MD trajectory, coordinates of every particle at each timestep
    ofp = fopen(ofn,"w");     //  Output of other quantities (T, P, gc, etc) at every timestep
    afp = fopen(afn,"w");    //  Average T, P, gc, etc from the simulation
    
    int NumTime;
    if (strcmp(atype,"He")==0) {
        
        // dt in natural units of time s.t. in SI it is 5 f.s. for all other gasses
        dt = 0.2e-14/timefac;
        //  We will run the simulation for NumTime timesteps.
        //  The total time will be NumTime*dt in natural units
        //  And NumTime*dt multiplied by the appropriate conversion factor for time in seconds
        NumTime=50000;
    }
    else {
        dt = 0.5e-14/timefac;
        NumTime=200;
        
    }
    
    //  Put all the atoms in simple crystal lattice and give them random velocities
    //  that corresponds to the initial temperature we have specified
    initialize();
    gpuInit();
    
    //  Based on their positions, calculate the ininial intermolecular forces
    //  The accellerations of each particle will be defined from the forces and their
    //  mass, and this will allow us to update their positions via Newton's law
    computeAccelerations();
    CUDA_CHECK(cudaDeviceSynchronize());    // keeps this call out of the loop time
    forcesTime = 0.;
    
    
    // Print number of particles to the trajectory file
    fprintf(tfp,"%i\n",N);
    
    //  We want to calculate the average Temperature and Pressure for the simulation
    //  The variables need to be set to zero initially
    Pavg = 0;
    Tavg = 0;
    
    
    int tenp = floor(NumTime/10);
    fprintf(ofp,"  time (s)              T(t) (K)              P(t) (Pa)           Kinetic En. (n.u.)     Potential En. (n.u.) Total En. (n.u.)\n");
    printf("  PERCENTAGE OF CALCULATION COMPLETE:\n  [");
    const double tLoop = wallTime();
    for (i=0; i<NumTime+1; i++) {
        
        //  This just prints updates on progress of the calculation for the users convenience
        if (i==tenp) printf(" 10 |");
        else if (i==2*tenp) printf(" 20 |");
        else if (i==3*tenp) printf(" 30 |");
        else if (i==4*tenp) printf(" 40 |");
        else if (i==5*tenp) printf(" 50 |");
        else if (i==6*tenp) printf(" 60 |");
        else if (i==7*tenp) printf(" 70 |");
        else if (i==8*tenp) printf(" 80 |");
        else if (i==9*tenp) printf(" 90 |");
        else if (i==10*tenp) printf(" 100 ]\n");
        fflush(stdout);
        
        
        // This updates the positions and velocities using Newton's Laws
        // Also computes the Pressure as the sum of momentum changes from wall collisions / timestep
        // which is a Kinetic Theory of gasses concept of Pressure
        Press = VelocityVerlet(dt, i+1, tfp);
        Press *= PressFac;
        
        //  !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!
        //  Now we would like to calculate somethings about the system:
        //  Instantaneous mean velocity squared, Temperature, Pressure
        //  Potential, and Kinetic Energy
        //  We would also like to use the IGL to try to see if we can extract the gas constant
        mvs = MeanSquaredVelocity();
        KE = Kinetic();
        PE = Epot;
        
        // Temperature from Kinetic Theory
        Temp = m*mvs/(3*kB) * TempFac;
        
        // Instantaneous gas constant and compressibility - not well defined because
        // pressure may be zero in some instances because there will be zero wall collisions,
        // pressure may be very high in some instances because there will be a number of collisions
        gc = NA*Press*(Vol*VolFac)/(N*Temp);
        Z  = Press*(Vol*VolFac)/(N*kBSI*Temp);
        
        Tavg += Temp;
        Pavg += Press;
        
        fprintf(ofp,"  %8.4e  %20.8f  %20.8f %20.8f  %20.8f  %20.8f \n",i*dt*timefac,Temp,Press,KE, PE, KE+PE);
        
        
    }
    
    const double loopTime = wallTime() - tLoop;
    
    // Because we have calculated the instantaneous temperature and pressure,
    // we can take the average over the whole simulation here
    Pavg /= NumTime;
    Tavg /= NumTime;
    Z = Pavg*(Vol*VolFac)/(N*kBSI*Tavg);
    gc = NA*Pavg*(Vol*VolFac)/(N*Tavg);
    fprintf(afp,"  Total Time (s)      T (K)               P (Pa)      PV/nT (J/(mol K))         Z           V (m^3)              N\n");
    fprintf(afp," --------------   -----------        ---------------   --------------   ---------------   ------------   -----------\n");
    fprintf(afp,"  %8.4e  %15.5f       %15.5f     %10.5f       %10.5f        %10.5e         %i\n",i*dt*timefac,Tavg,Pavg,gc,Z,Vol*VolFac,N);
    
    printf("\n  TO ANIMATE YOUR SIMULATION, OPEN THE FILE \n  '%s' WITH VMD AFTER THE SIMULATION COMPLETES\n",tfn);
    printf("\n  TO ANALYZE INSTANTANEOUS DATA ABOUT YOUR MOLECULE, OPEN THE FILE \n  '%s' WITH YOUR FAVORITE TEXT EDITOR OR IMPORT THE DATA INTO EXCEL\n",ofn);
    printf("\n  THE FOLLOWING THERMODYNAMIC AVERAGES WILL BE COMPUTED AND WRITTEN TO THE FILE  \n  '%s':\n",afn);
    printf("\n  AVERAGE TEMPERATURE (K):                 %15.5f\n",Tavg);
    printf("\n  AVERAGE PRESSURE  (Pa):                  %15.5f\n",Pavg);
    printf("\n  PV/nT (J * mol^-1 K^-1):                 %15.5f\n",gc);
    printf("\n  PERCENT ERROR of pV/nT AND GAS CONSTANT: %15.5f\n",100*fabs(gc-8.3144598)/8.3144598);
    printf("\n  THE COMPRESSIBILITY (unitless):          %15.5f \n",Z);
    printf("\n  TOTAL VOLUME (m^3):                      %10.5e \n",Vol*VolFac);
    printf("\n  NUMBER OF PARTICLES (unitless):          %i \n", N);
    
    
    
    
    fclose(tfp);
    fclose(ofp);
    fclose(afp);
    
    printf("\n  TIMING N=%i total_s=%.6f loop_s=%.6f\n", N, wallTime() - tStart, loopTime);
    printf("  GPU variant=%i bs=%i context_s=%.6f send_s=%.6f\n", VARIANT, BS, ctxTime, sendTime);
#ifdef GPU_PROFILE
    printf("  PROFILE forces_s=%.6f integ_s=%.6f reduce_s=%.6f\n", forcesTime, integTime, reduceTime);
#endif
    
    return 0;
}


double wallTime() {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec + 1e-9*ts.tv_nsec;
}


void initialize() {
    int n, p, i, j, k;
    double pos;
    
    // Number of atoms in each direction
    n = int(ceil(pow(N, 1.0/3)));
    
    //  spacing between atoms along a given direction
    pos = L / n;
    
    //  index for number of particles assigned positions
    p = 0;
    //  initialize positions
    for (i=0; i<n; i++) {
        for (j=0; j<n; j++) {
            for (k=0; k<n; k++) {
                if (p<N) {
                    
                    r[p][0] = (i + 0.5)*pos;
                    r[p][1] = (j + 0.5)*pos;
                    r[p][2] = (k + 0.5)*pos;
                }
                p++;
            }
        }
    }
    
    // Call function to initialize velocities
    initializeVelocities();
    
    /***********************************************
     *   Uncomment if you want to see what the initial positions and velocities are
     printf("  Printing initial positions!\n");
     for (i=0; i<N; i++) {
     printf("  %6.3e  %6.3e  %6.3e\n",r[i][0],r[i][1],r[i][2]);
     }
     
     printf("  Printing initial velocities!\n");
     for (i=0; i<N; i++) {
     printf("  %6.3e  %6.3e  %6.3e\n",v[i][0],v[i][1],v[i][2]);
     }
     */
    
    
    
}   


//  Function to calculate the averaged velocity squared
double MeanSquaredVelocity() { return v2Sum / N; }
double Kinetic()             { return m * v2Sum / 2.; }

//  Adds to (ax, ay, az, p) the contribution of an atom at distance (dx, dy, dz)
__device__ static inline void pairForce(double dx, double dy, double dz,
                                        double &ax, double &ay, double &az, double &p) {
    const double inv2 = 1.0 / (dx*dx + dy*dy + dz*dz);
    const double inv6 = inv2*inv2*inv2;
    const double f    = 24.0 * inv6 * inv2 * (2.0*inv6 - 1.0);
    ax += dx*f;  ay += dy*f;  az += dz*f;
    p  += inv6 * (inv6 - 1.0);
}

//   Uses the derivative of the Lennard-Jones potential to calculate
//   the forces on each atom.  Then uses a = F/m to calculate the
//   accelleration of each atom.
//   Thread i visits every j != i and only writes a[i] and pot[i]: no data races.
#if VARIANT < 3
__global__ void forces(const double *r, double *a, double *pot, int n) {
    const int i = blockIdx.x * blockDim.x + threadIdx.x;
    if (i >= n) return;

    const double xi = r[IX(i,0)], yi = r[IX(i,1)], zi = r[IX(i,2)];
    double ax = 0., ay = 0., az = 0., p = 0.;

    for (int j = 0; j < n; j++) {
        if (j == i) continue;
        pairForce(xi - r[IX(j,0)], yi - r[IX(j,1)], zi - r[IX(j,2)], ax, ay, az, p);
    }
    a[IX(i,0)] = ax;  a[IX(i,1)] = ay;  a[IX(i,2)] = az;
    pot[i] = p;
}
#else
__global__ void forces(const double *r, double *a, double *pot, int n) {
    __shared__ double sx[BS], sy[BS], sz[BS];
    const int t = threadIdx.x;
    const int i = blockIdx.x * BS + t;
    //  In the last block there are threads without an atom. They cannot return:
    //  they still load their part of each block of atoms and reach the barriers.
    const bool active = i < n;

    double xi = 0., yi = 0., zi = 0.;
    if (active) { xi = r[IX(i,0)];  yi = r[IX(i,1)];  zi = r[IX(i,2)]; }
    double ax = 0., ay = 0., az = 0., p = 0.;

    for (int j0 = 0; j0 < n; j0 += BS) {
        const int len = (n - j0 < BS) ? n - j0 : BS;
        if (t < len) {
            sx[t] = r[IX(j0+t,0)];  sy[t] = r[IX(j0+t,1)];  sz[t] = r[IX(j0+t,2)];
        }
        __syncthreads();    // block of atoms complete

        if (active)
            for (int k = 0; k < len; k++) {
                if (j0 + k == i) continue;
                pairForce(xi - sx[k], yi - sy[k], zi - sz[k], ax, ay, az, p);
            }
        __syncthreads();    // everyone finished reading before the next load
    }
    if (active) {
        a[IX(i,0)] = ax;  a[IX(i,1)] = ay;  a[IX(i,2)] = az;
        pot[i] = p;
    }
}
#endif

void computeAccelerations() {
    const double t0 = wallTime();
    forces<<<gridSize(N), BS>>>(d_r, d_a, d_pot, N);
    CUDA_CHECK(cudaGetLastError());
    addPhase(forcesTime, t0);
}

//  Sums pot, v2 and ps over all atoms (waits for the pending kernels)
#if VARIANT < 4
static double gpuSum(double *d, int n) {
    thrust::device_ptr<double> p(d);
    return thrust::reduce(p, p + n, 0.0);
}

static void gpuReduce(double sum[3]) {
    sum[0] = gpuSum(d_pot, N);
    sum[1] = gpuSum(d_v2, N);
    sum[2] = gpuSum(d_ps, N);
}
#else
__global__ void reduce3(const double *pot, const double *v2, const double *ps,
                        double *part, int n) {
    __shared__ double s[3][BS];
    const int t = threadIdx.x;
    const int i = blockIdx.x * BS + t;

    s[0][t] = (i < n) ? pot[i] : 0.;
    s[1][t] = (i < n) ? v2[i]  : 0.;
    s[2][t] = (i < n) ? ps[i]  : 0.;
    __syncthreads();

    //  In each step the first 'half' threads add the value of the second half
    for (int half = BS/2; half >= 1; half /= 2) {
        if (t < half)
            for (int q = 0; q < 3; q++) s[q][t] += s[q][t+half];
        __syncthreads();
    }
    if (t == 0)
        for (int q = 0; q < 3; q++) part[3*blockIdx.x + q] = s[q][0];
}

static void gpuReduce(double sum[3]) {
    static double part[3 * ((MAXPART + BS - 1) / BS)];
    const int nb = gridSize(N);
    reduce3<<<nb, BS>>>(d_pot, d_v2, d_ps, d_part, N);
    CUDA_CHECK(cudaGetLastError());
    CUDA_CHECK(cudaMemcpy(part, d_part, 3 * nb * sizeof(double), cudaMemcpyDeviceToHost));

    sum[0] = sum[1] = sum[2] = 0.;
    for (int b = 0; b < nb; b++)
        for (int q = 0; q < 3; q++) sum[q] += part[3*b + q];
}
#endif

__global__ void kickDrift(double *r, double *v, const double *a, double dt, int n) {
    const int i = blockIdx.x * blockDim.x + threadIdx.x;
    if (i >= n) return;
    for (int k = 0; k < 3; k++) {
        const int c = IX(i,k);
        r[c] += v[c]*dt + 0.5*a[c]*dt*dt;
        v[c] += 0.5*a[c]*dt;
    }
}

__global__ void kickWalls(const double *r, double *v, const double *a, double *v2,
                          double *ps, double dt, double L, double m, int n) {
    const int i = blockIdx.x * blockDim.x + threadIdx.x;
    if (i >= n) return;
    double s = 0., p = 0.;
    for (int k = 0; k < 3; k++) {
        const int c = IX(i,k);
        double vk = v[c] + 0.5*a[c]*dt;
        if (r[c] < 0.) { vk = -vk;  p += 2*m*fabs(vk)/dt; }
        if (r[c] >= L) { vk = -vk;  p += 2*m*fabs(vk)/dt; }
        v[c] = vk;
        s += vk*vk;
    }
    v2[i] = s;
    ps[i] = p;
}

// returns sum of dv/dt*m/A (aka Pressure) from elastic collisions with walls
double VelocityVerlet(double dt, int iter, FILE *fp) {
    double sum[3];

    double t0 = wallTime();
    kickDrift<<<gridSize(N), BS>>>(d_r, d_v, d_a, dt, N);
    CUDA_CHECK(cudaGetLastError());
    addPhase(integTime, t0);

    computeAccelerations();

    t0 = wallTime();
    kickWalls<<<gridSize(N), BS>>>(d_r, d_v, d_a, d_v2, d_ps, dt, L, m, N);
    CUDA_CHECK(cudaGetLastError());
    addPhase(integTime, t0);

    t0 = wallTime();
    gpuReduce(sum);
    addPhase(reduceTime, t0);

    Epot  = 4.0 * epsilon * sum[0];    // each pair is counted twice
    v2Sum = sum[1];
    return sum[2] / (6*L*L);
}

void initializeVelocities() {
    
    int i, j;
    
    for (i=0; i<N; i++) {
        
        for (j=0; j<3; j++) {
            //  Pull a number from a Gaussian Distribution
            v[i][j] = gaussdist();
            
        }
    }
    
    // Vcm = sum_i^N  m*v_i/  sum_i^N  M
    // Compute center-of-mas velocity according to the formula above
    double vCM[3] = {0, 0, 0};
    
    for (i=0; i<N; i++) {
        for (j=0; j<3; j++) {
            
            vCM[j] += m*v[i][j];
            
        }
    }
    
    
    for (i=0; i<3; i++) vCM[i] /= N*m;
    
    //  Subtract out the center-of-mass velocity from the
    //  velocity of each particle... effectively set the
    //  center of mass velocity to zero so that the system does
    //  not drift in space!
    for (i=0; i<N; i++) {
        for (j=0; j<3; j++) {
            
            v[i][j] -= vCM[j];
            
        }
    }
    
    //  Now we want to scale the average velocity of the system
    //  by a factor which is consistent with our initial temperature, Tinit
    double vSqdSum, lambda;
    vSqdSum=0.;
    for (i=0; i<N; i++) {
        for (j=0; j<3; j++) {
            
            vSqdSum += v[i][j]*v[i][j];
            
        }
    }
    
    lambda = sqrt( 3*(N-1)*Tinit/vSqdSum);
    
    for (i=0; i<N; i++) {
        for (j=0; j<3; j++) {
            
            v[i][j] *= lambda;
            
        }
    }
}


//  Numerical recipes Gaussian distribution number generator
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
        
        return v2*fac;
    } else {
        
        available = false;
        return gset;
        
    }
}
