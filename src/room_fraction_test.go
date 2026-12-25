package main

import (
	"fmt"
	"reflect"
	"testing"

	mqtt "github.com/eclipse/paho.mqtt.golang"
)

const (
	topRoom = 33 // Room_Thermostat_Temp
	topZ2   = 57 // Z2_Temp
)

// roomPacket is capturedPacket with other zone 2 sensor, room and fraction values.
func roomPacket(t *testing.T, z2Sensor, room, z2, fraction byte) []byte {
	t.Helper()
	data := mustDecodeHex(t, capturedPacket)
	data[22] = z2Sensor<<4 | data[22]&0x0f
	data[156] = room + 128
	data[140] = z2 + 128
	data[119] = fraction<<3 | data[119]&0b11000111
	return data
}

func TestRoomFraction(t *testing.T) {
	tests := []struct {
		name                       string
		sensor, room, z2, fraction byte
		wantRoom, wantZ2           string
	}{
		{"whole", 3, 25, 25, 1, "25", "25"},
		{"half", 3, 25, 25, 3, "25.50", "25.50"},
		{"quarter", 3, 25, 25, 2, "25.25", "25.25"},
		{"three quarters", 3, 25, 25, 4, "25.75", "25.75"},
		{"empty field", 3, 25, 25, 0, "25", "25"},
		{"unknown code", 3, 25, 25, 7, "25", "25"},
		{"zone 2 on water temperature, equal by chance", 1, 25, 25, 3, "25", "25"},
		{"zone 2 on an external thermostat", 2, 25, 25, 3, "25", "25"},
		{"zone 2 on a thermistor", 4, 25, 25, 3, "25", "25"},
		{"bytes differ", 3, 25, 31, 3, "25", "31"},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			data := roomPacket(t, tt.sensor, tt.room, tt.z2, tt.fraction)
			if got := decodeTopic(data, topRoom); got != tt.wantRoom {
				t.Errorf("Room_Thermostat_Temp = %q, want %q", got, tt.wantRoom)
			}
			if got := decodeTopic(data, topZ2); got != tt.wantZ2 {
				t.Errorf("Z2_Temp = %q, want %q", got, tt.wantZ2)
			}
		})
	}
}

// valueClient records the values published to one topic.
type valueClient struct {
	mqtt.Client
	topic  string
	values []string
}

func (c *valueClient) Publish(topic string, _ byte, _ bool, payload interface{}) mqtt.Token {
	if topic == c.topic {
		c.values = append(c.values, fmt.Sprint(payload))
	}
	return &mqtt.DummyToken{}
}

func resetRoomState(t *testing.T) {
	t.Helper()
	reset := func() {
		clearActData()
		actDataMu.Lock()
		lastRoomTemp = map[int]string{}
		actDataMu.Unlock()
	}
	reset()
	t.Cleanup(reset)
}

func TestRoomFractionWaitsForTwoEqualPackets(t *testing.T) {
	p := func(room, fraction byte) []byte { return roomPacket(t, 3, room, room, fraction) }
	tests := []struct {
		name    string
		packets [][]byte
		want    []string
	}{
		{"steady", [][]byte{p(25, 1), p(25, 1), p(25, 1)}, []string{"25"}},
		{"one packet is not enough", [][]byte{p(25, 1)}, nil},
		// The whole degree can change one packet before the fraction.
		{"24.5 to 25.0 hides 25.5", [][]byte{p(24, 3), p(24, 3), p(25, 3), p(25, 1), p(25, 1)}, []string{"24.50", "25"}},
		{"25.0 to 24.5 hides 24.0", [][]byte{p(25, 1), p(25, 1), p(24, 1), p(24, 3), p(24, 3)}, []string{"25", "24.50"}},
		{"glitch back to the old value", [][]byte{p(25, 1), p(25, 1), p(25, 3), p(25, 1), p(25, 1)}, []string{"25"}},
	}
	for _, topic := range []int{topRoom, topZ2} {
		for _, tt := range tests {
			t.Run(AllTopics[topic].TopicName+"/"+tt.name, func(t *testing.T) {
				resetRoomState(t)
				c := &valueClient{topic: config.Mqtt_topic_base + "/" + AllTopics[topic].TopicName}
				for _, data := range tt.packets {
					decode_heatpump_data(data, c)
				}
				if !reflect.DeepEqual(c.values, tt.want) {
					t.Errorf("published %q, want %q", c.values, tt.want)
				}
			})
		}
	}
}

func TestRoomTempRefreshDoesNotPublishAGlitch(t *testing.T) {
	resetRoomState(t)
	c := &valueClient{topic: config.Mqtt_topic_base + "/Room_Thermostat_Temp"}
	decode_heatpump_data(roomPacket(t, 3, 24, 24, 3), c)
	decode_heatpump_data(roomPacket(t, 3, 24, 24, 3), c)
	clearActData() // the periodic forced refresh
	decode_heatpump_data(roomPacket(t, 3, 25, 25, 3), c)
	decode_heatpump_data(roomPacket(t, 3, 25, 25, 1), c)
	decode_heatpump_data(roomPacket(t, 3, 25, 25, 1), c)
	if want := []string{"24.50", "25"}; !reflect.DeepEqual(c.values, want) {
		t.Errorf("published %q, want %q", c.values, want)
	}
}

func TestRoomTempWithoutFractionIsPublishedAtOnce(t *testing.T) {
	resetRoomState(t)
	c := &valueClient{topic: config.Mqtt_topic_base + "/Z2_Temp"}
	decode_heatpump_data(roomPacket(t, 1, 25, 31, 3), c)
	decode_heatpump_data(roomPacket(t, 1, 25, 32, 3), c)
	if want := []string{"31", "32"}; !reflect.DeepEqual(c.values, want) {
		t.Errorf("published %q, want %q", c.values, want)
	}
}
