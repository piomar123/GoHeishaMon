package main

import (
	"encoding/hex"
	"strings"
	"sync"

	mqtt "github.com/eclipse/paho.mqtt.golang"
	"github.com/pando85/GoHeishaMon/src/logger"
)

// Raw packet publishing (config PublishRaw, off by default): every 203-byte
// reply from the heat pump is published as lowercase hex to
// <raw base>/main (or /extra for the 0x21 block) when it differs from the
// previous one of its kind, and again after the ForceRefreshTime refresh. It is
// meant for collecting the bytes no topic decodes yet. Only replies to the
// queries the app already sends are published; nothing extra is sent.

var (
	lastRaw   = map[string]string{}
	lastRawMu sync.Mutex
)

// rawTopicBase is Mqtt_raw_base, or by default the sibling "raw" of a topic
// base ending in "/main" (HeishaMon's layout), otherwise "<topic base>/raw".
func rawTopicBase() string {
	if config.Mqtt_raw_base != "" {
		return config.Mqtt_raw_base
	}
	if base := strings.TrimSuffix(config.Mqtt_topic_base, "/main"); base != config.Mqtt_topic_base {
		return base + "/raw"
	}
	return config.Mqtt_topic_base + "/raw"
}

// rawChanged records the packet and reports whether it differs from the last
// one of the same kind.
func rawChanged(kind string, packet []byte) (string, bool) {
	value := hex.EncodeToString(packet)
	lastRawMu.Lock()
	defer lastRawMu.Unlock()
	if lastRaw[kind] == value {
		return value, false
	}
	lastRaw[kind] = value
	return value, true
}

func publishRaw(packet []byte, mclient mqtt.Client) {
	if !config.PublishRaw {
		return
	}
	kind := "main"
	if packet[3] == 0x21 {
		kind = "extra"
	}
	if value, changed := rawChanged(kind, packet); changed {
		token := mclient.Publish(rawTopicBase()+"/"+kind, byte(0), false, value)
		if token.Wait() && token.Error() != nil {
			logger.Error("Fail to publish, %v", token.Error())
		}
	}
}

func clearRaw() {
	lastRawMu.Lock()
	lastRaw = map[string]string{}
	lastRawMu.Unlock()
}
