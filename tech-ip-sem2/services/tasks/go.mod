module github.com/sun1tar/MIREA-TIP-Practice-25/tech-ip-sem2/tasks

go 1.22

require (
    github.com/google/uuid v1.6.0
    github.com/lib/pq v1.10.9
    github.com/prometheus/client_golang v1.20.5
    github.com/redis/go-redis/v9 v9.7.3
    github.com/sirupsen/logrus v1.9.4
    github.com/sun1tar/MIREA-TIP-Practice-25/tech-ip-sem2/proto v0.0.0
    github.com/sun1tar/MIREA-TIP-Practice-25/tech-ip-sem2/shared v0.0.0
    google.golang.org/grpc v1.64.0
)

require (
    github.com/beorn7/perks v1.0.1 // indirect
    github.com/cespare/xxhash/v2 v2.3.0 // indirect
    github.com/dgryski/go-rendezvous v0.0.0-20200823014737-9f7001d12a5f // indirect
    github.com/klauspost/compress v1.17.9 // indirect
    github.com/munnerz/goautoneg v0.0.0-20191010083416-a7dc8b61c822 // indirect
    github.com/prometheus/client_model v0.6.1 // indirect
    github.com/prometheus/common v0.55.0 // indirect
    github.com/prometheus/procfs v0.15.1 // indirect
    golang.org/x/net v0.26.0 // indirect
    golang.org/x/sys v0.22.0 // indirect
    golang.org/x/text v0.16.0 // indirect
    google.golang.org/genproto/googleapis/rpc v0.0.0-20240318140521-94a12d6c2237 // indirect
    google.golang.org/protobuf v1.34.2 // indirect
)

replace (
    github.com/sun1tar/MIREA-TIP-Practice-25/tech-ip-sem2/proto => ../../proto
    github.com/sun1tar/MIREA-TIP-Practice-25/tech-ip-sem2/shared => ../../shared
)