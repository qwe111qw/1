package libmihomo

import (
	"encoding/json"
	"fmt"
	"strings"

	"gopkg.in/yaml.v3"
)

type clashDoc struct {
	Proxies []map[string]interface{} `yaml:"proxies"`
	Rules   []string                 `yaml:"rules"`
}

func str(v interface{}) string {
	switch t := v.(type) {
	case string:
		return t
	case nil:
		return ""
	default:
		return fmt.Sprintf("%v", t)
	}
}

func portOf(v interface{}) int {
	switch t := v.(type) {
	case int:
		return t
	case int64:
		return int(t)
	case float64:
		return int(t)
	}
	return 0
}

func sub(m map[string]interface{}, key string) map[string]interface{} {
	if v, ok := m[key].(map[string]interface{}); ok {
		return v
	}
	return nil
}

func stringList(v interface{}) []interface{} {
	if arr, ok := v.([]interface{}); ok {
		return arr
	}
	return nil
}

// clashYAMLToSingbox converts the Clash YAML produced by the iOS app into a
// sing-box config with a local mixed inbound (127.0.0.1:7899) and Clash API
// (127.0.0.1:9090). The selected MATCH node, if present, becomes route.final.
func clashYAMLToSingbox(yamlText string) (string, error) {
	var doc clashDoc
	if err := yaml.Unmarshal([]byte(yamlText), &doc); err != nil {
		return "", fmt.Errorf("解析 Clash 配置失败: %w", err)
	}
	var outbounds []interface{}
	var tags []string
	for _, p := range doc.Proxies {
		name := str(p["name"])
		if name == "" || str(p["server"]) == "" || portOf(p["port"]) == 0 {
			continue
		}
		ob, ok := toSingboxOutbound(p)
		if !ok {
			continue
		}
		outbounds = append(outbounds, ob)
		tags = append(tags, name)
	}
	if len(tags) == 0 {
		return "", fmt.Errorf("没有可转换的节点（支持的协议：ss/vmess/vless/trojan/hysteria2/tuic/anytls/socks/http）")
	}
	selector := map[string]interface{}{
		"type": "selector", "tag": "PROXY", "outbounds": tags, "default": tags[0],
	}
	outbounds = append([]interface{}{selector}, outbounds...)
	outbounds = append(outbounds, map[string]interface{}{"type": "direct", "tag": "direct"})

	final := "PROXY"
	for _, line := range doc.Rules {
		t := strings.TrimSpace(strings.TrimPrefix(strings.TrimSpace(line), "-"))
		if !strings.HasPrefix(strings.ToUpper(t), "MATCH,") {
			continue
		}
		target := strings.TrimSpace(strings.SplitN(t, ",", 2)[1])
		if target == "" {
			continue
		}
		if target == "DIRECT" {
			final = "direct"
			continue
		}
		for _, tag := range tags {
			if tag == target {
				final = tag
				break
			}
		}
	}

	cfg := map[string]interface{}{
		"log": map[string]interface{}{"level": "info"},
		"inbounds": []interface{}{
			map[string]interface{}{
				"type": "mixed", "tag": "mixed-in",
				"listen": "127.0.0.1", "listen_port": 7899,
			},
		},
		"outbounds": outbounds,
		"route": map[string]interface{}{
			"rules": []interface{}{map[string]interface{}{"action": "sniff"}},
			"final": final,
		},
		"dns": map[string]interface{}{
			"servers": []interface{}{
				map[string]interface{}{"type": "udp", "tag": "dns", "server": "223.5.5.5"},
				map[string]interface{}{"type": "udp", "tag": "dns2", "server": "119.29.29.29"},
			},
			"final": "dns",
		},
		"experimental": map[string]interface{}{
			"clash_api": map[string]interface{}{"external_controller": "127.0.0.1:9090"},
		},
	}
	b, err := json.Marshal(cfg)
	if err != nil {
		return "", err
	}
	return string(b), nil
}

func toSingboxOutbound(m map[string]interface{}) (map[string]interface{}, bool) {
	typ := strings.ToLower(str(m["type"]))
	name := str(m["name"])
	server := str(m["server"])
	port := portOf(m["port"])
	out := map[string]interface{}{"tag": name, "server": server, "server_port": port}

	tlsOn := false
	if v, ok := m["tls"].(bool); ok {
		tlsOn = v
	}
	if _, ok := m["reality-opts"].(map[string]interface{}); ok {
		tlsOn = true
	}
	sni := str(m["sni"])
	if sni == "" {
		sni = str(m["servername"])
	}
	insecure, _ := m["skip-cert-verify"].(bool)
	tlsMap := map[string]interface{}{"enabled": true}
	if sni != "" {
		tlsMap["server_name"] = sni
	}
	if insecure {
		tlsMap["insecure"] = true
	}
	if alpn := stringList(m["alpn"]); len(alpn) > 0 {
		tlsMap["alpn"] = alpn
	}
	if fp := str(m["client-fingerprint"]); fp != "" {
		tlsMap["utls"] = map[string]interface{}{"enabled": true, "fingerprint": fp}
	}
	if ro, ok := m["reality-opts"].(map[string]interface{}); ok {
		tlsMap["reality"] = map[string]interface{}{
			"enabled":    true,
			"public_key": str(ro["public-key"]),
			"short_id":   str(ro["short-id"]),
		}
		if str(m["client-fingerprint"]) == "" {
			tlsMap["utls"] = map[string]interface{}{"enabled": true, "fingerprint": "chrome"}
		}
		delete(tlsMap, "insecure")
	}

	addTransport := func(out map[string]interface{}) {
		netw := strings.ToLower(str(m["network"]))
		switch netw {
		case "ws":
			tr := map[string]interface{}{"type": "ws", "path": "/"}
			if ws := sub(m, "ws-opts"); ws != nil {
				if p := str(ws["path"]); p != "" {
					tr["path"] = p
				}
				if h := sub(ws, "headers"); h != nil {
					host := str(h["Host"])
					if host == "" {
						host = str(h["host"])
					}
					if host != "" {
						tr["headers"] = map[string]interface{}{"Host": host}
					}
				}
			}
			out["transport"] = tr
		case "grpc":
			svc := ""
			if g := sub(m, "grpc-opts"); g != nil {
				svc = str(g["grpc-service-name"])
			}
			out["transport"] = map[string]interface{}{"type": "grpc", "service_name": svc}
		case "http", "h2":
			tr := map[string]interface{}{"type": "http"}
			if h := sub(m, "http-opts"); h != nil {
				if p := str(h["path"]); p != "" {
					tr["path"] = []string{p}
				}
				if hdr := sub(h, "headers"); hdr != nil {
					tr["headers"] = hdr
				}
			}
			out["transport"] = tr
		}
	}

	switch typ {
	case "ss", "shadowsocks":
		out["type"] = "shadowsocks"
		out["method"] = str(m["cipher"])
		out["password"] = str(m["password"])
	case "socks5", "socks":
		out["type"] = "socks"
		out["version"] = "5"
		if u := str(m["username"]); u != "" {
			out["username"] = u
		}
		if p := str(m["password"]); p != "" {
			out["password"] = p
		}
	case "http":
		out["type"] = "http"
		if u := str(m["username"]); u != "" {
			out["username"] = u
		}
		if p := str(m["password"]); p != "" {
			out["password"] = p
		}
		if tlsOn {
			out["tls"] = tlsMap
		}
	case "anytls":
		out["type"] = "anytls"
		out["password"] = str(m["password"])
		out["tls"] = tlsMap
	case "tuic":
		out["type"] = "tuic"
		out["uuid"] = str(m["uuid"])
		out["password"] = str(m["password"])
		out["udp_relay_mode"] = "native"
		if cc := str(m["congestion-controller"]); cc != "" {
			out["congestion_control"] = cc
		}
		out["tls"] = tlsMap
	case "hysteria2", "hy2":
		out["type"] = "hysteria2"
		out["password"] = str(m["password"])
		out["tls"] = tlsMap
		if obfs := str(m["obfs"]); obfs != "" {
			out["obfs"] = map[string]interface{}{"type": obfs, "password": str(m["obfs-password"])}
		}
	case "hysteria":
		out["type"] = "hysteria"
		if a := str(m["auth-str"]); a != "" {
			out["auth_str"] = a
		}
		if u := str(m["up"]); u != "" {
			out["up_mbps"] = u
		}
		if d := str(m["down"]); d != "" {
			out["down_mbps"] = d
		}
		out["tls"] = tlsMap
	case "vless":
		out["type"] = "vless"
		out["uuid"] = str(m["uuid"])
		if flow := str(m["flow"]); flow != "" {
			out["flow"] = flow
		}
		if tlsOn {
			out["tls"] = tlsMap
		}
		addTransport(out)
	case "vmess":
		out["type"] = "vmess"
		out["uuid"] = str(m["uuid"])
		out["security"] = str(m["cipher"])
		if a := portOf(m["alterId"]); a > 0 {
			out["alter_id"] = a
		}
		if tlsOn {
			out["tls"] = tlsMap
		}
		addTransport(out)
	case "trojan":
		out["type"] = "trojan"
		out["password"] = str(m["password"])
		out["tls"] = tlsMap
		addTransport(out)
	default:
		return nil, false
	}
	return out, true
}
