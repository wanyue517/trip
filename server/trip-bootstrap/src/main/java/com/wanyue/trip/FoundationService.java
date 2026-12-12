package com.wanyue.trip;

import org.springframework.context.annotation.Profile;
import org.springframework.stereotype.Service;

@Service
@Profile("!poc")
class FoundationService {
    private final SchemaVersionRepository repository;

    FoundationService(SchemaVersionRepository repository) {
        this.repository = repository;
    }

    Status status() { return new Status("UP", repository.currentVersion()); }

    record Status(String database, String schemaVersion) {}
}
