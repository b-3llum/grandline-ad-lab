# Lab Architecture

## Network and domain layout

```mermaid
graph TB
    subgraph Internet
        YOU["You (RDP from your IP)"]
    end

    subgraph AWS["AWS VPC — 172.16.0.0/16"]

        subgraph WG["worldgov.local (forest root)"]
            WGDC["wg-dc<br/>172.16.1.10<br/>Forest Root DC + DNS"]
        end

        subgraph CP["cipherpol.worldgov.local (child domain)"]
            CPDC["cp-dc<br/>172.16.2.10<br/>Child DC + DNS + AD CS"]
            CPADMIN["cp-adminsrv<br/>172.16.2.11<br/>AppLocker + Delegation"]
            CPMGMT["cp-mgmt<br/>172.16.2.12<br/>SQL 2019 + DA session"]
            CPCI["cp-ci<br/>172.16.3.11<br/>Jenkins :8080"]
            CPSTUDENT["cp-student<br/>172.16.3.100<br/>Attacker Box"]
        end

        subgraph WANO["wano.local (separate forest)"]
            WANODC["wano-dc<br/>172.16.4.10<br/>Forest Root DC + SQL"]
        end

    end

    YOU -- "RDP 3389<br/>(your IP only)" --> CPSTUDENT

    WGDC <-- "Parent-Child<br/>Trust" --> CPDC
    WGDC <-- "Forest Trust<br/>(bidirectional)" --> WANODC

    CPMGMT -- "SQL Linked Server" --> WANODC
```

## Attack path

```mermaid
graph LR
    A["cp-student<br/>(you start here)"] --> B["cp-ci<br/>Jenkins weak creds"]
    B --> C["cp-adminsrv<br/>AppLocker bypass +<br/>Unconstrained delegation"]
    C --> D["cp-mgmt<br/>Kerberoast SQL svc +<br/>Steal DA creds"]
    D --> E["cp-dc<br/>DCSync + ESC3"]
    E --> F["wg-dc<br/>Child-to-root +<br/>Enterprise Admin"]

    D -- "DB link<br/>xp_cmdshell" --> G["wano-dc<br/>Cross-forest via<br/>SQL linked server"]
```

## Misconfigurations by host

```mermaid
graph TD
    subgraph "cp-ci"
        M1["Jenkins LTS<br/>Weak admin password<br/>Build-step shell command"]
    end

    subgraph "cp-adminsrv"
        M2["AppLocker enforced<br/>Bypassable path exclusion"]
        M3["Unconstrained delegation<br/>on computer object"]
    end

    subgraph "cp-mgmt"
        M4["Kerberoastable SQL svc account<br/>Weak password + SPN"]
        M5["SQL linked server to wano-dc<br/>xp_cmdshell enabled"]
        M6["DA scheduled task<br/>Creds left in memory"]
    end

    subgraph "cp-dc"
        M7["AD CS ESC3 template<br/>Enrollable by Domain Users"]
    end
```
