package main

import "testing"

func TestAuditSettingRequiresExplicitApproval(t *testing.T) {
	for _, tc := range []struct {
		value            string
		audited, invalid bool
	}{
		{"", false, false},
		{"false", false, false},
		{"true", true, false},
		{"1", false, true},
		{"yes", false, true},
		{"TRUE", false, true},
	} {
		got, err := auditSetting(tc.value)
		if got != tc.audited || (err != nil) != tc.invalid {
			t.Errorf("auditSetting(%q) returned %v, %v", tc.value, got, err)
		}
	}
}
