package main

import "testing"

func TestRawChanged(t *testing.T) {
	clearRaw()
	a := []byte{0x71, 0x6c, 0x01, 0x10, 0x05}
	b := []byte{0x71, 0x6c, 0x01, 0x10, 0x06}
	if v, ok := rawChanged("main", a); !ok || v != "716c011005" {
		t.Fatalf("first packet: %q %v", v, ok)
	}
	if _, ok := rawChanged("main", a); ok {
		t.Error("same packet reported as changed")
	}
	if _, ok := rawChanged("extra", a); !ok {
		t.Error("kinds must be tracked separately")
	}
	if _, ok := rawChanged("main", b); !ok {
		t.Error("changed packet not reported")
	}
	clearRaw()
	if _, ok := rawChanged("main", b); !ok {
		t.Error("packet not republished after clearRaw")
	}
}

func TestRawTopicBase(t *testing.T) {
	saved := config
	defer func() { config = saved }()
	config.Mqtt_topic_base = "panasonic_heat_pump/main"
	if got := rawTopicBase(); got != "panasonic_heat_pump/raw" {
		t.Errorf("got %q", got)
	}
	config.Mqtt_topic_base = "hp"
	if got := rawTopicBase(); got != "hp/raw" {
		t.Errorf("got %q", got)
	}
	config.Mqtt_raw_base = "x/y"
	if got := rawTopicBase(); got != "x/y" {
		t.Errorf("got %q", got)
	}
}
