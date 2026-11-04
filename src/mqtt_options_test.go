package main

import (
	"testing"
	"time"
)

// After a Wi-Fi outage of ~11 min, paho's default 10 min cap on the reconnect backoff kept
// MQTT down for up to 10 more minutes, while the heat pump was read but nothing was published.
func TestMQTTReconnectsSoonAfterAnOutage(t *testing.T) {
	opts := mqttClientOptions()
	if !opts.AutoReconnect {
		t.Fatal("auto reconnect is off")
	}
	if opts.MaxReconnectInterval > time.Minute {
		t.Fatalf("reconnect attempts can be %v apart, want at most 1m", opts.MaxReconnectInterval)
	}
}
