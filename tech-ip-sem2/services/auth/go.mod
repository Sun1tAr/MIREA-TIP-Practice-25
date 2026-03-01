module github.com/sun1tar/MIREA-TIP-Practice-25/tech-ip-sem2/auth

go 1.22

require (
    github.com/sirupsen/logrus v1.9.4
    github.com/sun1tar/MIREA-TIP-Practice-25/tech-ip-sem2/proto v0.0.0
    github.com/sun1tar/MIREA-TIP-Practice-25/tech-ip-sem2/shared v0.0.0-00010101000000-000000000000
    google.golang.org/grpc v1.64.0
)

require (
    github.com/google/uuid v1.6.0 // indirect
    golang.org/x/net v0.22.0 // indirect
    golang.org/x/sys v0.18.0 // indirect
    golang.org/x/text v0.14.0 // indirect
    google.golang.org/genproto/googleapis/rpc v0.0.0-20240318140521-94a12d6c2237 // indirect
    google.golang.org/protobuf v1.33.0 // indirect
)

replace (
    github.com/sun1tar/MIREA-TIP-Practice-25/tech-ip-sem2/proto => ../../proto
    github.com/sun1tar/MIREA-TIP-Practice-25/tech-ip-sem2/shared => ../../shared
)