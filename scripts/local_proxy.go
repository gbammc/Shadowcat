package libbox

import (
	"errors"
	"net/netip"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-box/protocol/mixed"
	"github.com/sagernet/sing/common/json/badoption"
)

type LocalProxy struct {
	scope *adapter.Scope
}

func (s *CommandServer) StartLocalProxy(port int32) (*LocalProxy, error) {
	if port < 1024 || port > 65535 {
		return nil, errors.New("invalid local proxy port")
	}
	instance := s.StartedService.Instance()
	if instance == nil || instance.Box() == nil {
		return nil, errors.New("tunnel is not running")
	}

	const tag = "shadowcat-local"
	box := instance.Box()
	logger := box.LogFactory().NewLogger("inbound/mixed[" + tag + "]")
	scope := adapter.NewScope(instance.Context(), logger)
	loopback := badoption.Addr(netip.MustParseAddr("127.0.0.1"))
	inbound, err := mixed.NewInbound(scope.Context(), box.Router(), logger, tag, option.HTTPMixedInboundOptions{
		ListenOptions: option.ListenOptions{Listen: &loopback, ListenPort: uint16(port)},
	})
	if err == nil {
		err = scope.Start(tag, inbound, adapter.StartStateStart)
	}
	if err != nil {
		scope.Close()
		return nil, err
	}
	return &LocalProxy{scope: scope}, nil
}

func (p *LocalProxy) Close() error {
	return p.scope.Close()
}
