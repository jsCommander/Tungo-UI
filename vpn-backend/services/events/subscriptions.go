package events

import (
	"context"
	"encoding/json"
	"errors"
	"sync/atomic"
	"time"
)

// Topic holds one pending publication, never the last delivered value.
// Bind the initial reader before Ready. The zero value has no subscribers.
type Topic[T any] struct {
	name, instanceID string
	bus              *Bus
	current          func() (T, error)
	pending          atomic.Pointer[publication[T]]
}

type publication[T any] struct {
	data    T
	refresh bool
}

func (t *Topic[T]) Bind(read func() (T, error)) *Topic[T] {
	t.current = read
	return t
}

func (t *Topic[T]) BindValue(read func() T) *Topic[T] {
	return t.Bind(func() (T, error) { return read(), nil })
}

func (t *Topic[T]) Current() (T, error) {
	if t.current == nil {
		var zero T
		return zero, errors.New("event has no current value")
	}
	return t.current()
}

// Publish immutable data in the same critical section as the state change.
func (t *Topic[T]) Publish(data T) {
	t.enqueue(&publication[T]{data: data})
}

// Refresh reads committed data at delivery time. Concurrent database writers
// may return out of commit order, so their return values cannot be broadcast.
func (t *Topic[T]) Refresh() {
	t.enqueue(&publication[T]{refresh: true})
}

// Invalidate replaces only an already queued value with a fresh read.
// For transient data without a reader, the superseded value is skipped.
func (t *Topic[T]) Invalidate() {
	if t != nil {
		if old := t.pending.Load(); old != nil && !old.refresh {
			t.pending.CompareAndSwap(old, &publication[T]{refresh: true})
		}
	}
}

func (t *Topic[T]) enqueue(next *publication[T]) {
	if t != nil && t.bus != nil && t.pending.Swap(next) == nil {
		t.bus.changes <- t
	}
}

type source interface {
	initial() (message, error)
	take(subscribed bool) (message, error)
}

func register[T any](b *Bus, t *Topic[T], name string) {
	t.name, t.bus = name, b
	b.sources = append(b.sources, t)
}

func (t *Topic[T]) take(subscribed bool) (message, error) {
	next := t.pending.Swap(nil)
	if !subscribed || next == nil {
		return message{}, nil
	}
	if next.refresh {
		return t.readCurrent()
	}
	return t.message(next.data), nil
}

func (t *Topic[T]) initial() (message, error) {
	// A queued value must not roll back a new subscriber's initial read.
	if t.current != nil {
		t.Invalidate()
	}
	return t.readCurrent()
}

func (t *Topic[T]) readCurrent() (message, error) {
	if t.current == nil {
		return message{}, nil
	}
	data, err := t.Current()
	return t.message(data), err
}

func (t *Topic[T]) message(data T) message {
	return message{Name: t.name, Data: data, InstanceID: t.instanceID}
}

type subscriber chan []byte
type subscriptions struct {
	ctx         context.Context
	join, leave chan subscriber
	start       chan message
	changes     chan source
	sources     []source
}

func newSubscriptions(ctx context.Context) subscriptions {
	return subscriptions{ctx: ctx, join: make(chan subscriber), leave: make(chan subscriber), start: make(chan message)}
}

func (b *Bus) Subscribe(ctx context.Context) (<-chan []byte, func()) {
	out := make(subscriber, 32)
	select {
	case b.join <- out:
		return out, func() {
			select {
			case b.leave <- out:
			case <-b.ctx.Done():
			}
		}
	case <-ctx.Done():
	case <-b.ctx.Done():
	}
	close(out)
	return out, func() {}
}

// Ready hands the configured readers to Run before admitting new subscriptions.
func (b *Bus) Ready() {
	select {
	case b.start <- message{}:
	case <-b.ctx.Done():
	}
}

// Run alone owns the subscribers. A slow client reconnects for fresh values.
func (b *Bus) Run() {
	clients := make(map[subscriber]struct{})
	defer func() {
		for out := range clients {
			close(out)
		}
	}()
	send := func(to subscriber, m message) {
		data, err := json.Marshal(m)
		for out := range clients {
			if to != nil && out != to {
				continue
			}
			if err == nil {
				select {
				case out <- data:
					continue
				default:
				}
			}
			delete(clients, out)
			close(out)
		}
	}
	stage := startup("starting", nil)
	start := b.start
	var changes <-chan source
	var traffic <-chan time.Time
	initial := func(to subscriber) {
		for _, topic := range b.sources {
			m, err := topic.initial()
			if err != nil {
				send(to, readFailure())
				return
			} else if m.Name != "" {
				send(to, m)
			}
		}
	}
	broadcast := func(topic source) {
		m, err := topic.take(len(clients) > 0)
		if err != nil {
			send(nil, readFailure())
		} else if m.Name != "" {
			send(nil, m)
		}
	}
	for {
		select {
		case <-b.ctx.Done():
			return
		case out := <-b.join:
			if len(clients) >= 64 {
				close(out)
				continue
			}
			clients[out] = struct{}{}
			if start != nil {
				send(out, stage)
			} else {
				initial(out)
			}
		case out := <-b.leave:
			delete(clients, out)
		case next := <-start:
			if next.Name != "" {
				stage = next
				send(nil, stage)
			} else {
				start, changes = nil, b.changes
				if len(clients) > 0 {
					initial(nil)
				}
			}
		case topic := <-changes:
			if topic == &b.Traffic && len(clients) > 0 {
				traffic = time.After(time.Second)
			} else {
				broadcast(topic)
			}
		case <-traffic:
			traffic = nil
			broadcast(&b.Traffic)
		}
	}
}
