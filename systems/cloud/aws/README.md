# AWS deployment, Study 1 (all four schemes, one region)

Region `ap-southeast-1` (Singapore), seven instances, Amazon Linux 2023, created by hand.

| Instance | Private IP | Type | Zone | Setup role |
|---|---|---|---|---|
| hmf-hmfaudit | 172.31.30.54 | m7g.large | 1a | `hmfaudit` |
| hmf-evseb | 172.31.25.138 | m7g.large | 1a | `evseb` |
| hmf-dhtbacked | 172.31.30.237 | m7g.large | 1a | `dhtbacked` |
| hmf-blas | 172.31.16.70 | m7g.large | 1a | `blas` |
| hmf-cloudprovider | 172.31.40.21 | m7g.large | 1b | `cloudprovider` |
| hmf-blockchainanchor | 172.31.17.186 | t4g.medium | 1a | `blockchainanchor` |
| hmf-runner | 172.31.40.79 | m7g.xlarge | 1b | `runner` |

The private IPs are in `cloud.env.aws`; change them there if an instance is replaced.
Database data is on the gp3 boot volume unless a second volume is attached.

## 1. Security group

The instances must accept, from their own security group, TCP 9042, 5432 and 8545.
SSH (22) should be open only to your own address.

## 2. Set up each instance (databases and anchor first, runner last)

Log in as `ec2-user`, install Git (`sudo dnf install -y git`), then:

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
- **Disk.** gp3 volumes (check IOPS and throughput in the console). The instance type can cap
  them lower and above its baseline only bursts. Record use with
  `bash systems/cloud/monitor.sh <dir>` on every database instance and the runner.
- **Zones.** The runner and shared PostgreSQL are in one zone and the Cassandras and BLAS
  PostgreSQL in another, so BLAS pays a cross-zone round trip to its database that the
  others do not pay to PostgreSQL. Put all instances in one zone for comparable timings.
- **Regions.** `multiregion` spans four logical HMF Regions in one AWS region. Call it
  multi-logical-Region verification, not cross-region performance.

## Not covered yet

Multi-region, replication (RF=3) and tiled or versioned trees (Study 2) need code
that does not exist yet, so there are no instances or scripts for them.
