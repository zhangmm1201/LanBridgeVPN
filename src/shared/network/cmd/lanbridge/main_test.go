package main

import (
	"bufio"
	"bytes"
	"context"
	"crypto/sha256"
	"fmt"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/mikuta0407/secon/internal/proto"
)

func TestSelfSignedPreflight(t *testing.T) {
	s := httptest.NewTLSServer(nil)
	defer s.Close()
	leaf := s.Certificate()
	want := fmt.Sprintf("CONFIRM %x", sha256.Sum256(leaf.Raw))
	result, err := checkCertificate(context.Background(), strings.TrimPrefix(s.URL, "https://"))
	if err != nil || result != want {
		t.Fatalf("wrong certificate challenge: %q %v", result, err)
	}
	if result, err := certificateCandidate(leaf, leaf.NotAfter.Add(time.Minute)); result != "" || err == nil {
		t.Fatal("expired certificate offered for trust")
	}
	other := *leaf
	other.RawIssuer = []byte("other issuer")
	if result, err := certificateCandidate(&other, time.Now()); result != "" || err == nil {
		t.Fatal("not a self-signed leaf")
	}
}

func TestBatchValidationAndTypedFailure(t *testing.T) {
	valid := `{"server":"example.org:443","hub":"Office","user":"alice","password":"validation"}`
	sc := bufio.NewScanner(strings.NewReader(strings.Join([]string{valid, "{}", valid}, "\n")))
	if err := validateProfiles(sc); err == nil || !strings.Contains(err.Error(), "第 2 条") {
		t.Fatal("failed row not reported", err)
	}
	var out bytes.Buffer
	writeFailure(&out, fmt.Errorf("login: %w", &proto.ServerError{Code: 9}))
	if !strings.Contains(out.String(), `"code":"credentials"`) || strings.Count(out.String(), "\n") != 1 {
		t.Fatal(out.String())
	}
}
