package l2
import("testing"; "github.com/insomniacslk/dhcp/dhcpv4"; "net")
func TestOtherSubnet(t *testing.T) {
 ack,err:=dhcpv4.New(dhcpv4.WithYourIP(net.IPv4(192,0,2,36)),dhcpv4.WithOption(dhcpv4.OptRouter(net.IPv4(192,0,2,1))))
 if err!=nil { t.Fatal(err) }
 lease,err:=leaseFromAck(ack)
 if err!=nil {t.Fatal(err)}
 if lease.Router.String()!="192.0.2.1" {t.Fatalf("unexpected override %v",lease.Router)}
}
