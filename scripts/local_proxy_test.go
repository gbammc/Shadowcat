package libbox

import (
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"testing"
	"time"

	"github.com/sagernet/sing-box/daemon"
)

func TestLocalProxy(t *testing.T) {
	echoPeer := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprint(w, r.RemoteAddr)
	})
	plain := httptest.NewServer(echoPeer)
	defer plain.Close()
	secure := httptest.NewTLSServer(echoPeer)
	defer secure.Close()

	reserve := func() *net.TCPListener {
		listener, err := net.Listen("tcp4", "127.0.0.1:0")
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { listener.Close() })
		return listener.(*net.TCPListener)
	}
	ss, existing, local := reserve(), reserve(), reserve()
	port := func(l net.Listener) int { return l.Addr().(*net.TCPAddr).Port }
	config := fmt.Sprintf(`{
        "log":{"level":"error"},
        "inbounds":[
            {"type":"shadowsocks","tag":"server","listen":"127.0.0.1","listen_port":%d,
             "method":"aes-128-gcm","password":"local-test","network":"tcp"},
            {"type":"direct","tag":"existing","listen":"127.0.0.1","listen_port":%d,
             "override_address":"127.0.0.1","override_port":1,"network":"tcp"}
        ],
        "outbounds":[
            {"type":"shadowsocks","tag":"proxy","server":"127.0.0.1","server_port":%d,
             "method":"aes-128-gcm","password":"local-test"},
            {"type":"direct","tag":"direct"}
        ],
        "route":{"final":"proxy","rules":[
            {"inbound":"server","port":1,"action":"route","outbound":"direct","override_port":%d},
            {"inbound":"server","port":2,"action":"route","outbound":"direct","override_port":%d}
        ]}
    }`, port(ss), port(existing), port(ss), port(plain.Listener), port(secure.Listener))
	applySetupOptions(&SetupOptions{WorkingPath: t.TempDir(), TempPath: t.TempDir()})
	ctx := baseContext(nil)
	server := &CommandServer{StartedService: daemon.NewStartedService(daemon.ServiceOptions{Context: ctx, LogMaxLines: 50})}
	defer server.StartedService.Close()
	ss.Close()
	existing.Close()
	if err := server.StartedService.StartOrReloadService(ctx, config, nil); err != nil {
		t.Fatal(err)
	}
	defer server.CloseService()

	get := func(t *testing.T, client *http.Client, target string) string {
		t.Helper()
		res, err := client.Get(target)
		if err != nil {
			t.Fatal(err)
		}
		defer res.Body.Close()
		body, err := io.ReadAll(res.Body)
		if err != nil || res.StatusCode != http.StatusOK || len(body) == 0 {
			t.Fatalf("GET %s: %v, %v, %q", target, res.Status, err, body)
		}
		return string(body)
	}
	live := &http.Client{Transport: &http.Transport{}, Timeout: 5 * time.Second}
	defer live.CloseIdleConnections()
	target := "http://" + existing.Addr().String()
	peer := get(t, live, target)
	for _, bad := range []int32{0, 1023, 65536, int32(port(local))} {
		if proxy, err := server.StartLocalProxy(bad); err == nil {
			proxy.Close()
			t.Fatalf("accepted invalid or occupied port %d", bad)
		}
	}
	local.Close()
	proxy, err := server.StartLocalProxy(int32(port(local)))
	if err != nil {
		t.Fatal(err)
	}
	defer proxy.Close()
	for _, scheme := range []string{"http", "socks5h"} {
		t.Run(scheme, func(t *testing.T) {
			endpoint := &url.URL{Scheme: scheme, Host: local.Addr().String()}
			transport := secure.Client().Transport.(*http.Transport).Clone()
			transport.Proxy = http.ProxyURL(endpoint)
			client := &http.Client{Transport: transport, Timeout: 5 * time.Second}
			defer client.CloseIdleConnections()
			get(t, client, "http://127.0.0.1:1")
			get(t, client, "https://127.0.0.1:2")
		})
	}
	if err := proxy.Close(); err != nil {
		t.Fatal(err)
	}
	if conn, err := net.DialTimeout("tcp", local.Addr().String(), time.Second); err == nil {
		conn.Close()
		t.Fatal("proxy still listening after stop")
	}
	if get(t, live, target) != peer {
		t.Fatal("existing Shadowsocks connection was interrupted")
	}
	restarted, err := server.StartLocalProxy(int32(port(local)))
	if err != nil {
		t.Fatal(err)
	}
	if err := restarted.Close(); err != nil {
		t.Fatal(err)
	}
}
