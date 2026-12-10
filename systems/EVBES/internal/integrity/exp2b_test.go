package integrity

import (
	"bytes"
	"context"
	"encoding/csv"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"testing"
	"time"
)

// Experiment 2B, EVSEB side: the corruption cases of the HMF-Audit 2B manifests,
// each localized by EVSEB's one detect-and-localize operation (the operation
// BenchmarkFairEVBESLocalizationAfterMismatch times: stored tree from the DHT and
// PostgreSQL, ciphertexts, root recomputation, localization).
//
// The cloud run's own source was not preserved. This rebuilds it from its saved
// results, which record the operation as "localization including storage reads
// and Merkle recomputation".
//
// FAIR_EXP2B_MANIFESTS names the directory holding queries.json and
// corruption.json; FAIR_EXP2B_OUT receives evseb_raw.csv and evseb_summary.csv.

type exp2bQueries struct {
	Queries []struct {
		ID       string `json:"id"`
		Ordinals []int  `json:"ordinals"`
	} `json:"queries"`
}

type exp2bCorruption struct {
	Cases []struct {
		QueryID          string `json:"query_id"`
		Count            int    `json:"count"`
		Locality         string `json:"corruption_locality"`
		Phase            string `json:"phase"`
		Repetition       int    `json:"repetition"`
		DistinctSegments int    `json:"distinct_segments"`
		Records          []struct {
			Ordinal int `json:"ordinal"`
		} `json:"records"`
	} `json:"cases"`
}

func readExp2BJSON(b *testing.B, path string, into any) {
	b.Helper()
	data, err := os.ReadFile(path)
	if err != nil {
		b.Fatal(err)
	}
	if err := json.Unmarshal(data, into); err != nil {
		b.Fatalf("%s: %v", path, err)
	}
}

type exp2bGroup struct {
	count     int
	locality  string
	latencies []float64
	nodes     int
	segments  int
}

func BenchmarkExp2BEVSEB(b *testing.B) {
	manifests, out := os.Getenv("FAIR_EXP2B_MANIFESTS"), os.Getenv("FAIR_EXP2B_OUT")
	if manifests == "" || out == "" {
		b.Skip("set FAIR_EXP2B_MANIFESTS and FAIR_EXP2B_OUT")
	}
	b.StopTimer()
	ctx := context.Background()
	var queries exp2bQueries
	var corruption exp2bCorruption
	readExp2BJSON(b, filepath.Join(manifests, "queries.json"), &queries)
	readExp2BJSON(b, filepath.Join(manifests, "corruption.json"), &corruption)
	database, dht, setup := sharedFairEVBES(b)

	candidates := map[string][]string{}
	for _, query := range queries.Queries {
		for _, ordinal := range query.Ordinals {
			if ordinal < 0 || ordinal >= setup.leafCount {
				b.Fatalf("%s: ordinal %d is outside the %d-record fixture", query.ID, ordinal, setup.leafCount)
			}
			candidates[query.ID] = append(candidates[query.ID], fairEVBESLID(ordinal))
		}
	}

	if err := os.MkdirAll(out, 0o755); err != nil {
		b.Fatal(err)
	}
	rawFile, err := os.Create(filepath.Join(out, "evseb_raw.csv"))
	if err != nil {
		b.Fatal(err)
	}
	defer rawFile.Close()
	raw := csv.NewWriter(rawFile)
	raw.Write([]string{"algorithm", "query_id", "corruption_count", "corruption_locality", "repetition",
		"distinct_segments", "latency_ms", "stored_tree_nodes", "status"})

	groups := map[string]*exp2bGroup{}
	var order []string
	for _, c := range corruption.Cases {
		batch, ok := candidates[c.QueryID]
		if !ok || len(c.Records) != c.Count {
			b.Fatalf("corruption case does not match the queries: %s m=%d", c.QueryID, c.Count)
		}
		tampered := make([]string, len(c.Records))
		for index, record := range c.Records {
			tampered[index] = fairEVBESLID(record.Ordinal)
		}
		if err := replaceFairEVBESTampers(ctx, database, tampered); err != nil {
			b.Fatal(err)
		}

		started := time.Now()
		stored, nodes, err := loadFairEVBESStoredTree(ctx, database, dht, batch)
		if err != nil {
			b.Fatal(err)
		}
		if !bytes.Equal(stored.Root, setup.anchor) {
			b.Fatal(ErrStoredTreeMismatch)
		}
		prepared, err := loadFairEVBESPrepared(ctx, database, batch, stored)
		if err != nil {
			b.Fatal(err)
		}
		_, computed, _ := RecomputeMerkleRootPrepared(prepared, stored)
		verified, intact, err := LocalizeComputed(prepared, computed, setup.anchor)
		elapsed := float64(time.Since(started)) / float64(time.Millisecond)

		if err != nil || intact {
			b.Fatalf("%s m=%d: integrity=%v err=%v", c.QueryID, c.Count, intact, err)
		}
		if err := validateFairEVBESVerifiedCandidates(batch, tampered, verified); err != nil {
			b.Fatalf("%s m=%d: %v", c.QueryID, c.Count, err)
		}
		if c.Phase != "measured" {
			continue
		}
		key := fmt.Sprintf("%06d/%s", c.Count, c.Locality)
		group := groups[key]
		if group == nil {
			group = &exp2bGroup{count: c.Count, locality: c.Locality}
			groups[key] = group
			order = append(order, key)
		}
		group.latencies = append(group.latencies, elapsed)
		group.nodes += nodes
		group.segments += c.DistinctSegments
		raw.Write([]string{"EVSEB", c.QueryID, strconv.Itoa(c.Count), c.Locality, strconv.Itoa(c.Repetition),
			strconv.Itoa(c.DistinctSegments), strconv.FormatFloat(elapsed, 'f', 6, 64), strconv.Itoa(nodes), "ok"})
		raw.Flush()
	}
	if err := clearFairEVBESTamper(ctx, database); err != nil {
		b.Fatal(err)
	}
	if err := raw.Error(); err != nil {
		b.Fatal(err)
	}

	summaryFile, err := os.Create(filepath.Join(out, "evseb_summary.csv"))
	if err != nil {
		b.Fatal(err)
	}
	defer summaryFile.Close()
	summary := csv.NewWriter(summaryFile)
	summary.Write([]string{"algorithm", "corruption_count", "corruption_locality", "attempted", "valid",
		"p50_latency_ms", "p95_latency_ms", "mean_latency_ms", "mean_stored_nodes", "mean_distinct_segments"})
	slices.Sort(order)
	for _, key := range order {
		group := groups[key]
		n := len(group.latencies)
		slices.Sort(group.latencies)
		total := 0.0
		for _, latency := range group.latencies {
			total += latency
		}
		// Nearest-rank percentiles, as in the HMF-Audit summary.
		rank := func(p int) float64 { return group.latencies[(p*n+99)/100-1] }
		format := func(v float64) string { return strconv.FormatFloat(v, 'f', 4, 64) }
		summary.Write([]string{"EVSEB", strconv.Itoa(group.count), group.locality, strconv.Itoa(n), strconv.Itoa(n),
			format(rank(50)), format(rank(95)), format(total / float64(n)),
			format(float64(group.nodes) / float64(n)), format(float64(group.segments) / float64(n))})
	}
	summary.Flush()
	if err := summary.Error(); err != nil {
		b.Fatal(err)
	}
}
