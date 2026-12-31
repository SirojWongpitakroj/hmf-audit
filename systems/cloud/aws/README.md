# AWS deployment, Study 1 (all four schemes, one region)

Region `ap-southeast-1` (Singapore), one availability zone, seven instances, Ubuntu 24.04.

| Instance | Private IP | Type | Data volume | Setup role |
|---|---|---|---|---|
| fair-hmfaudit | 10.148.0.12 | m7g.large | 20 GB gp3 | `hmfaudit` |
| fair-evseb | 10.148.0.13 | m7g.large | 20 GB gp3 | `evseb` |
| fair-dhtbacked | 10.148.0.14 | m7g.large | 20 GB gp3 | `dhtbacked` |
| fair-blas | 10.148.0.15 | m7g.large | 20 GB gp3 | `blas` |
| fair-cloudprovider | 10.148.0.16 | m7g.large | 60 GB gp3 | `cloudprovider` |
| fair-blockchainanchor | 10.148.0.17 | t3.medium | none | `blockchainanchor` |
| fair-runner | 10.148.0.18 | m7g.xlarge | 80 GB boot | `runner` |

m7g is used, not the burstable t4g, so that CPU credits do not change timings.

## 1. Create (on your machine)

```bash
export KEY_NAME=<your key pair in ap-southeast-1>
bash systems/cloud/aws/create-instances.sh            # shows what it would create
bash systems/cloud/aws/create-instances.sh --create   # creates it; billing starts
```

## 2. Set up each instance (databases and anchor first, runner last)

```bash
git clone --recurse-submodules -b kst2027-revision https://github.com/SirojWongpitakroj/hmf-audit.git
cd hmf-audit
bash systems/cloud/aws/setup.sh <role>    # asks for the database password; use the same one everywhere
```

Log out of the runner and back in once (docker group).

## 3. Run (on the runner)

```bash
cd hmf-audit && source .venv/bin/activate
bash systems/cloud/check.sh pre
tmux new -s fair
FAIR_CLOUD=1 ./reproduce.sh exp1 --smoke     # end-to-end check, numbers are not results
FAIR_CLOUD=1 ./reproduce.sh exp1
FAIR_CLOUD=1 ./reproduce.sh exp2a
FAIR_CLOUD=1 ./reproduce.sh exp2b
FAIR_CLOUD=1 ./reproduce.sh exp3
FAIR_CLOUD=1 ./reproduce.sh multiregion   # batches spanning the four logical Regions
./reproduce.sh robustness                 # in memory: sensitivity, cost-term ablation, mixed corruption
```

The runner downloads the Loghub Spark archive from Zenodo and builds the dataset
itself; `reproduce.sh` checks its SHA-256.

After an experiment has seeded the databases, run
`bash systems/cloud/storage-report.sh` on each database instance for storage sizes.

## Measurement settings (state these in the paper)

- **Order.** Schemes run one after another, never together, though three share one
  PostgreSQL instance. Run nothing else on any instance. Case order is fixed, not randomized.
- **Cache.** Warm. Databases are not restarted and page caches are not dropped; each case
  has 3 warm-ups and then 20 repetitions back to back.
- **What a repetition is.** Experiments 1 and 2A report the mean over a 250 ms window, so
  their percentiles are over window means, not single requests.
- **Concurrency.** `GOMAXPROCS=1` for every scheme. 8 concurrent reads for HMF-Audit's proof
  planner and for EVSEB's and DHT-backed's DHT lookups; BLAS reads PostgreSQL over one
  connection. HMF-Audit uses a PostgreSQL pool, the others a single connection; each
  request is issued one at a time. Seeding concurrency differs and is not timed. HMF-Audit also reads the logs
  and the proof in parallel; check whether the baselines' adapters do before claiming parity.
- **Cryptography.** The timed paths check integrity of stored ciphertext. None of the four
  decrypts logs, and DHT-backed does not re-verify producer signatures. EBS encryption is
  not part of any scheme.
- **Disk.** Every data volume is gp3 with 3000 IOPS and 125 MB/s. The instance can cap this
  below the volume (`create-instances.sh` prints the limits), and above its baseline it
  only bursts. Record use with `bash systems/cloud/monitor.sh <dir>` on every database
  instance and the runner, and check that no disk or CPU is saturated.
- **Regions.** `multiregion` spans four logical HMF Regions in one AWS zone. Call it
  multi-logical-Region verification, not cross-region performance.

## Not covered yet

Multi-region, replication (RF=3) and tiled or versioned trees (Study 2) need code
that does not exist yet, so there are no instances or scripts for them.
