CXX ?= g++
RUSTC ?= rustc
CXXFLAGS ?= -O2 -Wall -Wextra -Wpedantic
CPPFLAGS += $(shell pg_config --includedir 2>/dev/null | sed "s|^|-I|")
LDLIBS += -lpq

lr6: main.cpp
	$(CXX) $(CPPFLAGS) $(CXXFLAGS) -std=c++17 $(LDFLAGS) $< $(LDLIBS) -o $@

rust: lr6_rust

lr6_rust: rust/main.rs rust/database.rs
	$(RUSTC) --edition=2021 -O rust/main.rs -o $@

.PHONY: rust clean
clean:
	$(RM) lr6 lr6_rust
