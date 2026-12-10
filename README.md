# hmf-log-integrity: reproducing the experiments

This repository compares four log-integrity schemes on the same dataset, requests
and storage: **HMF-Audit** (proposed, `systems/hmf-audit` submodule), **BLAS**
(`systems/blas`), **DHT-backed** (`systems/dht-backed`) and **EVSEB**
(`systems/EVBES`). One command per experiment builds the data, runs it and plots it.

| Command | Experiment | Figure written |
|---|---|---|
| `bash reproduce.sh exp1` | Verification latency of all four systems, q = 1 to 4096 | `verification_latency.png` |
| `bash reproduce.sh exp2a` | Localization latency by q: ACHP, fixed-depth k = 16 and k = 4, EVSEB | `exp2a.png` |
| `bash reproduce.sh exp2b` | Localization latency by corrupted records, m = 1 to 32 at q = 1024 | `exp2b.png` |
| `bash reproduce.sh exp3` | HMF-Audit component ablation | `exp3_ablation/figure3_ablation_latency.png` |

Contents: [1. Clean clone](#1-clean-clone) · [2. Setup on one machine](#2-setup-on-one-machine) ·
[3. Setup on cloud instances](#3-setup-on-cloud-instances) · [4. Run](#4-run-the-experiments) ·
[5. Plot](#5-plot-the-results) · [6. What matches](#6-what-a-reproduction-matches)

## 1. Clean clone

```bash
git clone --recurse-submodules https://github.com/SirojWongpitakroj/hmf-audit.git
cd hmf-audit
```

Datasets are not in git; the first run downloads the Loghub Spark logs (183 MB)
and derives them.

Once Go and Python are installed, this checks the clone without any database. It
replays all 3,300 Exp. 2B cases in memory and compares their partition, node and
round counts with the final run (a few minutes, about 2 GB of RAM):

```bash
bash reproduce.sh exp2b --counts-only
```

## 2. Setup on one machine

The databases run in local Docker. For numbers to report, use
[the cloud instances](#3-setup-on-cloud-instances) instead.

**Hardware** for the 10M runs: 16 GB RAM with at least 8 GB free, and about 65 GB
of free disk (30 GB dataset files, 35 GB databases).

**Software:** Git, Go 1.27.0 or newer, Docker with Compose v2, Python 3.9 or newer,
and bash (on Windows, Git Bash).

Windows (PowerShell, then reopen it):

```powershell
winget install -e --id Git.Git
winget install -e --id GoLang.Go
winget install -e --id Python.Python.3.12
winget install -e --id Docker.DockerDesktop
```

Give Docker enough memory: put `[wsl2]` and `memory=8GB` on two lines in
`%UserProfile%\.wslconfig`, run `wsl --shutdown`, and start Docker Desktop.

macOS: `brew install git go python && brew install --cask docker`, then set
Docker Desktop's memory to at least 6 GB.

Ubuntu/Debian:

```bash
sudo apt update && sudo apt install -y git curl python3 python3-pip python3-venv
curl -LO https://go.dev/dl/go1.27.0.linux-amd64.tar.gz          # arm64: replace amd64
sudo rm -rf /usr/local/go && sudo tar -C /usr/local -xzf go1.27.0.linux-amd64.tar.gz
echo 'export PATH=$PATH:/usr/local/go/bin' >> ~/.profile && export PATH=$PATH:/usr/local/go/bin
curl -fsSL https://get.docker.com | sudo sh
sudo usermod -aG docker "$USER"                                  # log out and in again
```

**Python packages**, from the repository root:

```bash
python -m pip install -r requirements.txt
```

On macOS and Linux use a virtual environment, active whenever you run anything:
`python3 -m venv .venv && source .venv/bin/activate`, then the line above.

**Check:** `go version` (1.27.0 or newer), `docker compose version`, and
`docker run --rm hello-world`.

## 3. Setup on cloud instances

Seven Compute Engine VMs in `asia-southeast1-c`, one database engine per VM.
**They cost money while they run.**

| Instance | Internal IP | Type | Disk (boot + data) | Role |
|---|---|---|---|---|
| `hmfaudit` | 10.148.0.2 | t2a-standard-2 | 20 + 20 GB | Cassandra for HMF-Audit |
| `evseb` | 10.148.0.3 | t2a-standard-2 | 20 + 20 GB | Cassandra for EVSEB |
| `dhtbacked` | 10.148.0.4 | t2a-standard-2 | 20 + 20 GB | Cassandra for DHT-backed |
| `blas` | 10.148.0.5 | t2a-standard-2 | 20 + 20 GB | PostgreSQL for BLAS |
| `cloudprovider` | 10.148.0.6 | t2a-standard-2 | 20 + 60 GB | PostgreSQL: log storage of the other three |
| `blockchainanchor` | 10.148.0.7 | e2-medium | 20 GB | Hardhat blockchain node |
| `runner` | 10.148.0.8 | t2a-standard-4 | 80 GB | runs the benchmarks and plots |

### 3.1 Create the instances

On your own machine, in bash, with `gcloud` signed in and the project set:

```bash
bash systems/cloud/provision/create-vms.sh            # prints the commands, creates nothing
bash systems/cloud/provision/create-vms.sh --create   # creates VMs, data disks, firewall rule
```

On the `default` network, GCP's `default-allow-internal` rule also lets other VMs
of the project reach the database ports. If the project holds anything else, use a
dedicated network: `NETWORK=<name>` (10.148.0.0/20 subnet, SSH allowed).

### 3.2 Write `cloud.env`

Copy `systems/cloud/cloud.env.example` to `systems/cloud/cloud.env` and set:

```bash
CLOUD_HMF_CASSANDRA_HOST=10.148.0.2
CLOUD_EVSEB_CASSANDRA_HOST=10.148.0.3
CLOUD_DHT_CASSANDRA_HOST=10.148.0.4
CLOUD_BLAS_PG_HOST=10.148.0.5
CLOUD_SHARED_PG_HOST=10.148.0.6
CLOUD_ANCHOR_HOST=10.148.0.7
CLOUD_PG_PASSWORD=<choose one: letters and digits only>
```

The file is git-ignored. Never commit it.

### 3.3 Clone on every instance

```bash
for vm in hmfaudit evseb dhtbacked blas cloudprovider blockchainanchor runner; do
  gcloud compute ssh $vm --zone asia-southeast1-c --command \
    "sudo apt-get update -qq && sudo apt-get install -y -qq git && git clone https://github.com/SirojWongpitakroj/hmf-audit.git"
  gcloud compute scp systems/cloud/cloud.env $vm:hmf-audit/systems/cloud/cloud.env --zone asia-southeast1-c
  gcloud compute ssh $vm --zone asia-southeast1-c --command "sed -i 's/\r\$//' hmf-audit/systems/cloud/cloud.env"
done
```

### 3.4 Set up each instance

SSH in (`gcloud compute ssh <instance> --zone asia-southeast1-c`), `cd hmf-audit`,
run the instance's command, then its check. The scripts install Docker or Node.js
themselves and are safe to run again.

On the five database instances, first confirm the data disk is mounted:
`mountpoint /var/lib/fair-data`.

**`hmfaudit`**

```bash
bash systems/cloud/provision/cassandra-vm.sh hmf
sudo docker exec fair-cassandra cqlsh 10.148.0.2 -e 'DESCRIBE KEYSPACES'   # lists hmf_audit
```

**`evseb`**

```bash
bash systems/cloud/provision/cassandra-vm.sh evseb
sudo docker exec fair-cassandra cqlsh 10.148.0.3 -e 'DESCRIBE KEYSPACES'   # lists evseb
```

**`dhtbacked`**

```bash
bash systems/cloud/provision/cassandra-vm.sh dht
sudo docker exec fair-cassandra cqlsh 10.148.0.4 -e 'DESCRIBE KEYSPACES'   # lists dhtbacked
```

**`blas`**

```bash
bash systems/cloud/provision/postgres-vm.sh blas
sudo docker exec fair-postgres psql -U fair -d fair_benchmark -c '\dn'     # lists blas
```

**`cloudprovider`**

```bash
bash systems/cloud/provision/postgres-vm.sh shared
sudo docker exec fair-postgres psql -U fair -d fair_benchmark -c '\dn'     # lists hmf, evseb, dht
```

**`blockchainanchor`**

```bash
bash systems/cloud/provision/anchor-vm.sh
systemctl is-active fair-anchor                                            # active
```

After this VM restarts, run `anchor-vm.sh --deploy-only`: the chain is in memory.

**`runner`** (installs Go, Python with `.venv`, Docker, and fetches the submodule)

```bash
bash systems/cloud/provision/runner-vm.sh
exit                                          # log in again so the docker group applies
```

Then, in a new SSH session:

```bash
cd hmf-audit && source .venv/bin/activate
bash systems/cloud/check.sh pre               # ends with "all checks passed"
```

## 4. Run the experiments

From the repository root. On the cloud runner, activate `.venv` and
`export FAIR_CLOUD=1` first; without it the local Docker databases are used.

**Test each command first** (small dataset, 3 repetitions; its numbers are not results):

```bash
bash reproduce.sh exp1 --smoke        # likewise exp2a, exp2b, exp3
```

**Then run the experiments**, one at a time:

```bash
bash reproduce.sh exp1
bash reproduce.sh exp2a
bash reproduce.sh exp2b
bash reproduce.sh exp3
```

Each takes hours. Over SSH, keep it running after you disconnect:
`nohup bash reproduce.sh exp1 > exp1.log 2>&1 &`, then `tail -f exp1.log`.

Each command **truncates the benchmark schemas and keyspaces it uses**. Settings
are those of the final cloud runs: the skewed-tenant 10,000,000-record dataset
(SHA-256 `731a633d…`, checked before the run), 4 shards per region, 3 warm-ups,
20 repetitions, 250 ms timing window.

## 5. Plot the results

Each command plots when it finishes. Output is in
`systems/experiments/results/reproduce/<experiment>-<time>/` (`--output DIR`
changes it): the figure named in the table at the top, with its CSV values.

Copy the cloud results to your machine, then stop the instances:

```bash
gcloud compute scp --recurse runner:hmf-audit/systems/experiments/results/reproduce ./cloud-results --zone asia-southeast1-c
gcloud compute instances stop hmfaudit evseb dhtbacked blas cloudprovider blockchainanchor runner --zone asia-southeast1-c
```

Stopped instances still bill for disks; delete them when finished.

To plot again from saved results, without rerunning:

```bash
python systems/experiments/paper_figures.py exp1  <output dir>
python systems/experiments/paper_figures.py exp2a <output dir>
python systems/experiments/paper_figures.py exp2b <output dir>
python systems/experiments/postprocess.py exp3 --results-dir <output dir>/exp3_ablation --count 20
```

## 6. What a reproduction matches

* **Dataset:** bit-identical to the final runs.
* **Exp. 2B counts:** corrupted records, partition reads, node counts and rounds
  of every case match the final run; `exp2b` checks this at the end.
* **Latencies:** depend on hardware. Compare shapes and ratios, not milliseconds.

Part of the code behind the final Exp. 2A and 2B runs was never committed and has
been rebuilt:

| Rebuilt part | Basis | How closely it is checked |
|---|---|---|
| Fixed-depth k = 16 and k = 4 | saved diff; full reference proof | 2B read counts match; for 2A the full proof is inferred from saved allocation figures |
| ACHP bulk shortcut | compiled code of an earlier build | 2B node counts match; that 2A also ran with it on is assumed |
| EVSEB in Exp. 2B | saved results and their description | operation and cases follow them; original source and timer boundary unknown |

**Status (2026-12-10):** the dataset and the Exp. 2B counts are verified. No
experiment command has yet completed from start to finish, as a smoke test or at
10M, and the cloud scripts have not been run on real instances.

## Other documentation

* [`systems/experiments/README.md`](systems/experiments/README.md): options, and
  the older uniform-dataset pipeline (`run_pipeline.sh`)
* [`systems/cloud/README.md`](systems/cloud/README.md): cloud design and constraints
* [`systems/FAIR_BENCHMARK_PROTOCOL.md`](systems/FAIR_BENCHMARK_PROTOCOL.md): benchmark protocol
* [`dataset/README.md`](dataset/README.md): dataset preparation

Unit tests need no database: `CGO_ENABLED=0 go test ./...` in each module under
`systems/`. Five source-scan policy checks fail by design (one in `blas/audit`,
four in `dht-backed/internal/repo`).
