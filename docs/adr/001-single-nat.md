# ADR 001 — One NAT Gateway, subject to budget review

Status: proposed. Two AZs need outbound access for security updates and AWS APIs. Use a single NAT Gateway to reduce fixed cost compared with two. The other zone depends on the NAT zone for external egress and may incur cross-AZ data charges. A 24/7 estimate may still exceed $25; approve only a short lab test window after checking credits and calculator. Do not claim full egress HA.
