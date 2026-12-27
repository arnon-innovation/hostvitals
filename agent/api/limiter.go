package api

import (
	"math"
	"sync"
	"time"
)

// Each token may make perSecond requests a second on average, and burst at once.
const (
	perSecond = 10
	burst     = 20
)

type limiter struct {
	now func() time.Time

	mu        sync.Mutex
	remaining float64
	updated   time.Time
}

func newLimiter(now func() time.Time) *limiter {
	return &limiter{now: now, remaining: burst, updated: now()}
}

// take returns 0 when the request may go ahead, or else how many seconds to wait.
func (l *limiter) take() int {
	l.mu.Lock()
	defer l.mu.Unlock()
	now := l.now()
	l.remaining = min(burst, l.remaining+now.Sub(l.updated).Seconds()*perSecond)
	l.updated = now
	if l.remaining < 1 {
		return int(math.Ceil((1 - l.remaining) / perSecond))
	}
	l.remaining--
	return 0
}
