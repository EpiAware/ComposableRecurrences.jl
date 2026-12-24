# Internal Documentation

Documentation for `ComposableRecurrences`'s internal interface.

## Contents
- [Internal Documentation](internals#Internal-Documentation)
    - [Contents](internals#contents)
    - [Index](internals#index)
    - [Internal API](internals#Internal-API)

## Index
- [`ComposableRecurrences.TRACED_MIN_STRATA`](#ComposableRecurrences.TRACED_MIN_STRATA)
- [`ComposableRecurrences.Local`](#ComposableRecurrences.Local)
- [`ComposableRecurrences.Run`](#ComposableRecurrences.Run)
- [`Base.reverse`](#Base.reverse-Tuple{Recurrence})
- [`Base.transpose`](#Base.transpose-Tuple{Convolution})
- [`Base.vec`](#Base.vec-Tuple{ComposableRecurrences.State})
- [`ComposableRecurrences._add_hazard!`](#ComposableRecurrences._add_hazard!)
- [`ComposableRecurrences._add_table!`](#ComposableRecurrences._add_table!)
- [`ComposableRecurrences._add_value!`](#ComposableRecurrences._add_value!)
- [`ComposableRecurrences._add_value_partials!`](#ComposableRecurrences._add_value_partials!)
- [`ComposableRecurrences._alloc`](#ComposableRecurrences._alloc)
- [`ComposableRecurrences._any_delays`](#ComposableRecurrences._any_delays)
- [`ComposableRecurrences._applied`](#ComposableRecurrences._applied)
- [`ComposableRecurrences._applied_at`](#ComposableRecurrences._applied_at)
- [`ComposableRecurrences._array`](#ComposableRecurrences._array)
- [`ComposableRecurrences._back_block!`](#ComposableRecurrences._back_block!)
- [`ComposableRecurrences._back_scratch`](#ComposableRecurrences._back_scratch)
- [`ComposableRecurrences._block!`](#ComposableRecurrences._block!)
- [`ComposableRecurrences._block_args!`](#ComposableRecurrences._block_args!)
- [`ComposableRecurrences._block_back!`](#ComposableRecurrences._block_back!)
- [`ComposableRecurrences._block_back_args!`](#ComposableRecurrences._block_back_args!)
- [`ComposableRecurrences._block_size`](#ComposableRecurrences._block_size)
- [`ComposableRecurrences._bmax`](#ComposableRecurrences._bmax)
- [`ComposableRecurrences._bordered`](#ComposableRecurrences._bordered)
- [`ComposableRecurrences._by_cohort`](#ComposableRecurrences._by_cohort)
- [`ComposableRecurrences._capped_exp`](#ComposableRecurrences._capped_exp)
- [`ComposableRecurrences._chain_masses`](#ComposableRecurrences._chain_masses)
- [`ComposableRecurrences._check_argument`](#ComposableRecurrences._check_argument)
- [`ComposableRecurrences._check_coef_times`](#ComposableRecurrences._check_coef_times)
- [`ComposableRecurrences._check_coefficient`](#ComposableRecurrences._check_coefficient)
- [`ComposableRecurrences._check_growth_at`](#ComposableRecurrences._check_growth_at)
- [`ComposableRecurrences._check_kernel_args`](#ComposableRecurrences._check_kernel_args)
- [`ComposableRecurrences._check_lag_map`](#ComposableRecurrences._check_lag_map)
- [`ComposableRecurrences._check_lag_times`](#ComposableRecurrences._check_lag_times)
- [`ComposableRecurrences._check_lags`](#ComposableRecurrences._check_lags)
- [`ComposableRecurrences._check_no_delays`](#ComposableRecurrences._check_no_delays)
- [`ComposableRecurrences._check_no_step`](#ComposableRecurrences._check_no_step)
- [`ComposableRecurrences._check_reach`](#ComposableRecurrences._check_reach)
- [`ComposableRecurrences._check_reversed_record`](#ComposableRecurrences._check_reversed_record)
- [`ComposableRecurrences._check_reversed_tail`](#ComposableRecurrences._check_reversed_tail)
- [`ComposableRecurrences._check_route_kernel`](#ComposableRecurrences._check_route_kernel)
- [`ComposableRecurrences._check_step`](#ComposableRecurrences._check_step)
- [`ComposableRecurrences._check_transpose`](#ComposableRecurrences._check_transpose)
- [`ComposableRecurrences._check_transposed_times`](#ComposableRecurrences._check_transposed_times)
- [`ComposableRecurrences._coef_array`](#ComposableRecurrences._coef_array)
- [`ComposableRecurrences._coef_lags`](#ComposableRecurrences._coef_lags)
- [`ComposableRecurrences._coef_strata`](#ComposableRecurrences._coef_strata)
- [`ComposableRecurrences._coefficient_error`](#ComposableRecurrences._coefficient_error)
- [`ComposableRecurrences._cohort_item`](#ComposableRecurrences._cohort_item)
- [`ComposableRecurrences._colrange`](#ComposableRecurrences._colrange)
- [`ComposableRecurrences._column_eltype`](#ComposableRecurrences._column_eltype)
- [`ComposableRecurrences._column_mirror`](#ComposableRecurrences._column_mirror)
- [`ComposableRecurrences._colview`](#ComposableRecurrences._colview)
- [`ComposableRecurrences._continuous_masses`](#ComposableRecurrences._continuous_masses)
- [`ComposableRecurrences._convolve_masses`](#ComposableRecurrences._convolve_masses)
- [`ComposableRecurrences._convolve_masses!`](#ComposableRecurrences._convolve_masses!)
- [`ComposableRecurrences._convolve_masses_back!`](#ComposableRecurrences._convolve_masses_back!)
- [`ComposableRecurrences._copied`](#ComposableRecurrences._copied)
- [`ComposableRecurrences._correlate_masses!`](#ComposableRecurrences._correlate_masses!)
- [`ComposableRecurrences._cotangent_column`](#ComposableRecurrences._cotangent_column)
- [`ComposableRecurrences._cut`](#ComposableRecurrences._cut)
- [`ComposableRecurrences._day_values`](#ComposableRecurrences._day_values)
- [`ComposableRecurrences._delay_kernel`](#ComposableRecurrences._delay_kernel)
- [`ComposableRecurrences._dense_coef`](#ComposableRecurrences._dense_coef)
- [`ComposableRecurrences._dense_kernel`](#ComposableRecurrences._dense_kernel)
- [`ComposableRecurrences._dense_mirror`](#ComposableRecurrences._dense_mirror)
- [`ComposableRecurrences._dense_mirror_of`](#ComposableRecurrences._dense_mirror_of)
- [`ComposableRecurrences._dense_walk_back!`](#ComposableRecurrences._dense_walk_back!)
- [`ComposableRecurrences._dense_weights_back!`](#ComposableRecurrences._dense_weights_back!)
- [`ComposableRecurrences._densified`](#ComposableRecurrences._densified)
- [`ComposableRecurrences._densified_mirror`](#ComposableRecurrences._densified_mirror)
- [`ComposableRecurrences._derivative_steps`](#ComposableRecurrences._derivative_steps)
- [`ComposableRecurrences._descaled`](#ComposableRecurrences._descaled)
- [`ComposableRecurrences._device_fill`](#ComposableRecurrences._device_fill)
- [`ComposableRecurrences._device_ints`](#ComposableRecurrences._device_ints)
- [`ComposableRecurrences._device_lag_map_error`](#ComposableRecurrences._device_lag_map_error)
- [`ComposableRecurrences._device_route_kernels`](#ComposableRecurrences._device_route_kernels)
- [`ComposableRecurrences._device_routes`](#ComposableRecurrences._device_routes)
- [`ComposableRecurrences._device_walk_scratch`](#ComposableRecurrences._device_walk_scratch)
- [`ComposableRecurrences._device_weights_back!`](#ComposableRecurrences._device_weights_back!)
- [`ComposableRecurrences._device_window_sums`](#ComposableRecurrences._device_window_sums)
- [`ComposableRecurrences._device_window_sums_back!`](#ComposableRecurrences._device_window_sums_back!)
- [`ComposableRecurrences._discounted`](#ComposableRecurrences._discounted)
- [`ComposableRecurrences._discounted_column`](#ComposableRecurrences._discounted_column)
- [`ComposableRecurrences._discounted_matrix`](#ComposableRecurrences._discounted_matrix)
- [`ComposableRecurrences._discounted_scaled`](#ComposableRecurrences._discounted_scaled)
- [`ComposableRecurrences._dominant`](#ComposableRecurrences._dominant)
- [`ComposableRecurrences._each_segment`](#ComposableRecurrences._each_segment)
- [`ComposableRecurrences._earlier_lags`](#ComposableRecurrences._earlier_lags)
- [`ComposableRecurrences._eigen_jacobian`](#ComposableRecurrences._eigen_jacobian)
- [`ComposableRecurrences._eigen_pair`](#ComposableRecurrences._eigen_pair)
- [`ComposableRecurrences._eigen_step`](#ComposableRecurrences._eigen_step)
- [`ComposableRecurrences._eigen_step_scaled`](#ComposableRecurrences._eigen_step_scaled)
- [`ComposableRecurrences._entry_peak`](#ComposableRecurrences._entry_peak)
- [`ComposableRecurrences._exp_top`](#ComposableRecurrences._exp_top)
- [`ComposableRecurrences._fill_block!`](#ComposableRecurrences._fill_block!)
- [`ComposableRecurrences._fill_cohort!`](#ComposableRecurrences._fill_cohort!)
- [`ComposableRecurrences._fill_kernel`](#ComposableRecurrences._fill_kernel)
- [`ComposableRecurrences._first_known`](#ComposableRecurrences._first_known)
- [`ComposableRecurrences._first_mirror`](#ComposableRecurrences._first_mirror)
- [`ComposableRecurrences._fixed`](#ComposableRecurrences._fixed)
- [`ComposableRecurrences._flip`](#ComposableRecurrences._flip)
- [`ComposableRecurrences._flip_array`](#ComposableRecurrences._flip_array)
- [`ComposableRecurrences._flip_input`](#ComposableRecurrences._flip_input)
- [`ComposableRecurrences._flip_tail`](#ComposableRecurrences._flip_tail)
- [`ComposableRecurrences._fold!`](#ComposableRecurrences._fold!)
- [`ComposableRecurrences._fold_dense!`](#ComposableRecurrences._fold_dense!)
- [`ComposableRecurrences._fold_one`](#ComposableRecurrences._fold_one)
- [`ComposableRecurrences._fold_routes`](#ComposableRecurrences._fold_routes)
- [`ComposableRecurrences._fold_values!`](#ComposableRecurrences._fold_values!)
- [`ComposableRecurrences._gather_outputs!`](#ComposableRecurrences._gather_outputs!)
- [`ComposableRecurrences._given`](#ComposableRecurrences._given)
- [`ComposableRecurrences._growth`](#ComposableRecurrences._growth)
- [`ComposableRecurrences._growth_core`](#ComposableRecurrences._growth_core)
- [`ComposableRecurrences._growth_float`](#ComposableRecurrences._growth_float)
- [`ComposableRecurrences._growth_gain`](#ComposableRecurrences._growth_gain)
- [`ComposableRecurrences._growth_history`](#ComposableRecurrences._growth_history)
- [`ComposableRecurrences._growth_root`](#ComposableRecurrences._growth_root)
- [`ComposableRecurrences._growth_separate`](#ComposableRecurrences._growth_separate)
- [`ComposableRecurrences._growth_solve`](#ComposableRecurrences._growth_solve)
- [`ComposableRecurrences._growth_start`](#ComposableRecurrences._growth_start)
- [`ComposableRecurrences._growth_step`](#ComposableRecurrences._growth_step)
- [`ComposableRecurrences._growth_strata`](#ComposableRecurrences._growth_strata)
- [`ComposableRecurrences._growth_tol`](#ComposableRecurrences._growth_tol)
- [`ComposableRecurrences._has_delays`](#ComposableRecurrences._has_delays)
- [`ComposableRecurrences._has_negative`](#ComposableRecurrences._has_negative)
- [`ComposableRecurrences._has_pieces`](#ComposableRecurrences._has_pieces)
- [`ComposableRecurrences._has_strata`](#ComposableRecurrences._has_strata)
- [`ComposableRecurrences._hazard_mass`](#ComposableRecurrences._hazard_mass)
- [`ComposableRecurrences._hazard_partials`](#ComposableRecurrences._hazard_partials)
- [`ComposableRecurrences._history_lags`](#ComposableRecurrences._history_lags)
- [`ComposableRecurrences._imax`](#ComposableRecurrences._imax)
- [`ComposableRecurrences._in_time_order`](#ComposableRecurrences._in_time_order)
- [`ComposableRecurrences._in_unit`](#ComposableRecurrences._in_unit)
- [`ComposableRecurrences._increments_axpy!`](#ComposableRecurrences._increments_axpy!)
- [`ComposableRecurrences._increments_dot`](#ComposableRecurrences._increments_dot)
- [`ComposableRecurrences._inner_last`](#ComposableRecurrences._inner_last)
- [`ComposableRecurrences._inner_span`](#ComposableRecurrences._inner_span)
- [`ComposableRecurrences._inverse`](#ComposableRecurrences._inverse)
- [`ComposableRecurrences._inverse_or_zero`](#ComposableRecurrences._inverse_or_zero)
- [`ComposableRecurrences._is_masses`](#ComposableRecurrences._is_masses)
- [`ComposableRecurrences._isdelay`](#ComposableRecurrences._isdelay)
- [`ComposableRecurrences._iterate_until`](#ComposableRecurrences._iterate_until)
- [`ComposableRecurrences._joined`](#ComposableRecurrences._joined)
- [`ComposableRecurrences._keeps_fill`](#ComposableRecurrences._keeps_fill)
- [`ComposableRecurrences._keeps_fill_type`](#ComposableRecurrences._keeps_fill_type)
- [`ComposableRecurrences._kernel_rows`](#ComposableRecurrences._kernel_rows)
- [`ComposableRecurrences._kernel_strata`](#ComposableRecurrences._kernel_strata)
- [`ComposableRecurrences._lag_axis`](#ComposableRecurrences._lag_axis)
- [`ComposableRecurrences._lag_map!`](#ComposableRecurrences._lag_map!)
- [`ComposableRecurrences._lag_map_back!`](#ComposableRecurrences._lag_map_back!)
- [`ComposableRecurrences._lag_mapped`](#ComposableRecurrences._lag_mapped)
- [`ComposableRecurrences._lag_mapped_type`](#ComposableRecurrences._lag_mapped_type)
- [`ComposableRecurrences._lag_sums`](#ComposableRecurrences._lag_sums)
- [`ComposableRecurrences._lagged`](#ComposableRecurrences._lagged)
- [`ComposableRecurrences._lagged_at`](#ComposableRecurrences._lagged_at)
- [`ComposableRecurrences._largest_change`](#ComposableRecurrences._largest_change)
- [`ComposableRecurrences._largest_eigenvalue`](#ComposableRecurrences._largest_eigenvalue)
- [`ComposableRecurrences._link_masses`](#ComposableRecurrences._link_masses)
- [`ComposableRecurrences._links`](#ComposableRecurrences._links)
- [`ComposableRecurrences._load_outputs!`](#ComposableRecurrences._load_outputs!)
- [`ComposableRecurrences._log_scale`](#ComposableRecurrences._log_scale)
- [`ComposableRecurrences._log_step`](#ComposableRecurrences._log_step)
- [`ComposableRecurrences._map_lags`](#ComposableRecurrences._map_lags)
- [`ComposableRecurrences._mass_mirrors`](#ComposableRecurrences._mass_mirrors)
- [`ComposableRecurrences._masses`](#ComposableRecurrences._masses)
- [`ComposableRecurrences._masses_kernel`](#ComposableRecurrences._masses_kernel)
- [`ComposableRecurrences._matrix_at`](#ComposableRecurrences._matrix_at)
- [`ComposableRecurrences._maxlen`](#ComposableRecurrences._maxlen)
- [`ComposableRecurrences._mirror_at`](#ComposableRecurrences._mirror_at)
- [`ComposableRecurrences._mixed_scale`](#ComposableRecurrences._mixed_scale)
- [`ComposableRecurrences._mixes`](#ComposableRecurrences._mixes)
- [`ComposableRecurrences._nan_like`](#ComposableRecurrences._nan_like)
- [`ComposableRecurrences._ncols`](#ComposableRecurrences._ncols)
- [`ComposableRecurrences._nested_time_error`](#ComposableRecurrences._nested_time_error)
- [`ComposableRecurrences._newton_iterate`](#ComposableRecurrences._newton_iterate)
- [`ComposableRecurrences._newton_pair`](#ComposableRecurrences._newton_pair)
- [`ComposableRecurrences._newton_step`](#ComposableRecurrences._newton_step)
- [`ComposableRecurrences._no_censoring`](#ComposableRecurrences._no_censoring)
- [`ComposableRecurrences._no_record`](#ComposableRecurrences._no_record)
- [`ComposableRecurrences._no_scale`](#ComposableRecurrences._no_scale)
- [`ComposableRecurrences._no_walk`](#ComposableRecurrences._no_walk)
- [`ComposableRecurrences._one_step`](#ComposableRecurrences._one_step)
- [`ComposableRecurrences._over_same_day`](#ComposableRecurrences._over_same_day)
- [`ComposableRecurrences._over_time`](#ComposableRecurrences._over_time)
- [`ComposableRecurrences._over_time_error`](#ComposableRecurrences._over_time_error)
- [`ComposableRecurrences._overflows`](#ComposableRecurrences._overflows)
- [`ComposableRecurrences._padded`](#ComposableRecurrences._padded)
- [`ComposableRecurrences._pairwise_piecewise`](#ComposableRecurrences._pairwise_piecewise)
- [`ComposableRecurrences._partials_column`](#ComposableRecurrences._partials_column)
- [`ComposableRecurrences._peak_value`](#ComposableRecurrences._peak_value)
- [`ComposableRecurrences._pieces_type`](#ComposableRecurrences._pieces_type)
- [`ComposableRecurrences._piecewise`](#ComposableRecurrences._piecewise)
- [`ComposableRecurrences._power_settled`](#ComposableRecurrences._power_settled)
- [`ComposableRecurrences._power_step`](#ComposableRecurrences._power_step)
- [`ComposableRecurrences._pressure`](#ComposableRecurrences._pressure)
- [`ComposableRecurrences._pressure_forward`](#ComposableRecurrences._pressure_forward)
- [`ComposableRecurrences._pressure_kernel`](#ComposableRecurrences._pressure_kernel)
- [`ComposableRecurrences._pressure_rule`](#ComposableRecurrences._pressure_rule)
- [`ComposableRecurrences._pressure_run`](#ComposableRecurrences._pressure_run)
- [`ComposableRecurrences._pressure_step!`](#ComposableRecurrences._pressure_step!)
- [`ComposableRecurrences._primal_float`](#ComposableRecurrences._primal_float)
- [`ComposableRecurrences._primal_matrix`](#ComposableRecurrences._primal_matrix)
- [`ComposableRecurrences._rate_step`](#ComposableRecurrences._rate_step)
- [`ComposableRecurrences._record!`](#ComposableRecurrences._record!)
- [`ComposableRecurrences._reversed_stop`](#ComposableRecurrences._reversed_stop)
- [`ComposableRecurrences._root`](#ComposableRecurrences._root)
- [`ComposableRecurrences._route_coupling`](#ComposableRecurrences._route_coupling)
- [`ComposableRecurrences._route_forward!`](#ComposableRecurrences._route_forward!)
- [`ComposableRecurrences._route_mirrors`](#ComposableRecurrences._route_mirrors)
- [`ComposableRecurrences._route_op`](#ComposableRecurrences._route_op)
- [`ComposableRecurrences._routes_back!`](#ComposableRecurrences._routes_back!)
- [`ComposableRecurrences._routes_pressure!`](#ComposableRecurrences._routes_pressure!)
- [`ComposableRecurrences._row`](#ComposableRecurrences._row)
- [`ComposableRecurrences._row_dot`](#ComposableRecurrences._row_dot)
- [`ComposableRecurrences._row_route`](#ComposableRecurrences._row_route)
- [`ComposableRecurrences._rows_of`](#ComposableRecurrences._rows_of)
- [`ComposableRecurrences._safe_slope`](#ComposableRecurrences._safe_slope)
- [`ComposableRecurrences._safe_total`](#ComposableRecurrences._safe_total)
- [`ComposableRecurrences._scale_of`](#ComposableRecurrences._scale_of)
- [`ComposableRecurrences._scaled`](#ComposableRecurrences._scaled)
- [`ComposableRecurrences._scaled_power`](#ComposableRecurrences._scaled_power)
- [`ComposableRecurrences._scaled_sum`](#ComposableRecurrences._scaled_sum)
- [`ComposableRecurrences._scratch`](#ComposableRecurrences._scratch)
- [`ComposableRecurrences._segment`](#ComposableRecurrences._segment)
- [`ComposableRecurrences._segment_of`](#ComposableRecurrences._segment_of)
- [`ComposableRecurrences._separate`](#ComposableRecurrences._separate)
- [`ComposableRecurrences._set_weight!`](#ComposableRecurrences._set_weight!)
- [`ComposableRecurrences._settled`](#ComposableRecurrences._settled)
- [`ComposableRecurrences._skip`](#ComposableRecurrences._skip)
- [`ComposableRecurrences._solvable`](#ComposableRecurrences._solvable)
- [`ComposableRecurrences._split_index`](#ComposableRecurrences._split_index)
- [`ComposableRecurrences._split_rows`](#ComposableRecurrences._split_rows)
- [`ComposableRecurrences._stack`](#ComposableRecurrences._stack)
- [`ComposableRecurrences._stack_masses`](#ComposableRecurrences._stack_masses)
- [`ComposableRecurrences._stack_rows`](#ComposableRecurrences._stack_rows)
- [`ComposableRecurrences._stack_values`](#ComposableRecurrences._stack_values)
- [`ComposableRecurrences._start_time`](#ComposableRecurrences._start_time)
- [`ComposableRecurrences._start_times`](#ComposableRecurrences._start_times)
- [`ComposableRecurrences._strata_axis`](#ComposableRecurrences._strata_axis)
- [`ComposableRecurrences._strata_gain`](#ComposableRecurrences._strata_gain)
- [`ComposableRecurrences._strata_lag_sums`](#ComposableRecurrences._strata_lag_sums)
- [`ComposableRecurrences._strata_mixed`](#ComposableRecurrences._strata_mixed)
- [`ComposableRecurrences._strata_ragged`](#ComposableRecurrences._strata_ragged)
- [`ComposableRecurrences._stratified`](#ComposableRecurrences._stratified)
- [`ComposableRecurrences._stratified_rate`](#ComposableRecurrences._stratified_rate)
- [`ComposableRecurrences._stratified_type`](#ComposableRecurrences._stratified_type)
- [`ComposableRecurrences._survival_flat`](#ComposableRecurrences._survival_flat)
- [`ComposableRecurrences._survival_of`](#ComposableRecurrences._survival_of)
- [`ComposableRecurrences._table_back!`](#ComposableRecurrences._table_back!)
- [`ComposableRecurrences._table_back_through!`](#ComposableRecurrences._table_back_through!)
- [`ComposableRecurrences._table_contributions`](#ComposableRecurrences._table_contributions)
- [`ComposableRecurrences._table_convolve!`](#ComposableRecurrences._table_convolve!)
- [`ComposableRecurrences._table_covers`](#ComposableRecurrences._table_covers)
- [`ComposableRecurrences._table_entry`](#ComposableRecurrences._table_entry)
- [`ComposableRecurrences._table_group`](#ComposableRecurrences._table_group)
- [`ComposableRecurrences._table_groups`](#ComposableRecurrences._table_groups)
- [`ComposableRecurrences._table_inputs`](#ComposableRecurrences._table_inputs)
- [`ComposableRecurrences._table_kernel`](#ComposableRecurrences._table_kernel)
- [`ComposableRecurrences._table_mapped`](#ComposableRecurrences._table_mapped)
- [`ComposableRecurrences._table_mirror`](#ComposableRecurrences._table_mirror)
- [`ComposableRecurrences._table_of`](#ComposableRecurrences._table_of)
- [`ComposableRecurrences._table_scale`](#ComposableRecurrences._table_scale)
- [`ComposableRecurrences._table_step`](#ComposableRecurrences._table_step)
- [`ComposableRecurrences._tail_mirrors`](#ComposableRecurrences._tail_mirrors)
- [`ComposableRecurrences._time`](#ComposableRecurrences._time)
- [`ComposableRecurrences._time_length`](#ComposableRecurrences._time_length)
- [`ComposableRecurrences._time_slice`](#ComposableRecurrences._time_slice)
- [`ComposableRecurrences._transposed_back!`](#ComposableRecurrences._transposed_back!)
- [`ComposableRecurrences._transposed_rows`](#ComposableRecurrences._transposed_rows)
- [`ComposableRecurrences._transposed_split!`](#ComposableRecurrences._transposed_split!)
- [`ComposableRecurrences._uniform`](#ComposableRecurrences._uniform)
- [`ComposableRecurrences._unit`](#ComposableRecurrences._unit)
- [`ComposableRecurrences._unscale`](#ComposableRecurrences._unscale)
- [`ComposableRecurrences._value`](#ComposableRecurrences._value)
- [`ComposableRecurrences._value_type`](#ComposableRecurrences._value_type)
- [`ComposableRecurrences._values_at`](#ComposableRecurrences._values_at)
- [`ComposableRecurrences._values_eltype`](#ComposableRecurrences._values_eltype)
- [`ComposableRecurrences._values_type`](#ComposableRecurrences._values_type)
- [`ComposableRecurrences._walk`](#ComposableRecurrences._walk)
- [`ComposableRecurrences._walk_args`](#ComposableRecurrences._walk_args)
- [`ComposableRecurrences._walk_back`](#ComposableRecurrences._walk_back)
- [`ComposableRecurrences._walk_back_args`](#ComposableRecurrences._walk_back_args)
- [`ComposableRecurrences._walk_back_one!`](#ComposableRecurrences._walk_back_one!)
- [`ComposableRecurrences._walk_cohort!`](#ComposableRecurrences._walk_cohort!)
- [`ComposableRecurrences._walk_cohort_back!`](#ComposableRecurrences._walk_cohort_back!)
- [`ComposableRecurrences._walk_column`](#ComposableRecurrences._walk_column)
- [`ComposableRecurrences._walk_cotangent`](#ComposableRecurrences._walk_cotangent)
- [`ComposableRecurrences._walk_fill!`](#ComposableRecurrences._walk_fill!)
- [`ComposableRecurrences._walk_groups`](#ComposableRecurrences._walk_groups)
- [`ComposableRecurrences._walk_hazard!`](#ComposableRecurrences._walk_hazard!)
- [`ComposableRecurrences._walk_index`](#ComposableRecurrences._walk_index)
- [`ComposableRecurrences._walk_keeps`](#ComposableRecurrences._walk_keeps)
- [`ComposableRecurrences._walk_kept`](#ComposableRecurrences._walk_kept)
- [`ComposableRecurrences._walk_scratch`](#ComposableRecurrences._walk_scratch)
- [`ComposableRecurrences._walk_state`](#ComposableRecurrences._walk_state)
- [`ComposableRecurrences._walk_strata`](#ComposableRecurrences._walk_strata)
- [`ComposableRecurrences._walk_survival`](#ComposableRecurrences._walk_survival)
- [`ComposableRecurrences._walk_total!`](#ComposableRecurrences._walk_total!)
- [`ComposableRecurrences._walk_total_back!`](#ComposableRecurrences._walk_total_back!)
- [`ComposableRecurrences._walk_value`](#ComposableRecurrences._walk_value)
- [`ComposableRecurrences._walk_values`](#ComposableRecurrences._walk_values)
- [`ComposableRecurrences._walk_weights_back!`](#ComposableRecurrences._walk_weights_back!)
- [`ComposableRecurrences._walks_strata`](#ComposableRecurrences._walks_strata)
- [`ComposableRecurrences._walks_strata_type`](#ComposableRecurrences._walks_strata_type)
- [`ComposableRecurrences._weights_array`](#ComposableRecurrences._weights_array)
- [`ComposableRecurrences._weights_back!`](#ComposableRecurrences._weights_back!)
- [`ComposableRecurrences._weights_cotangent`](#ComposableRecurrences._weights_cotangent)
- [`ComposableRecurrences._weights_strata`](#ComposableRecurrences._weights_strata)
- [`ComposableRecurrences._window_before`](#ComposableRecurrences._window_before)
- [`ComposableRecurrences._window_sum_at!`](#ComposableRecurrences._window_sum_at!)
- [`ComposableRecurrences._window_sums`](#ComposableRecurrences._window_sums)
- [`ComposableRecurrences._window_sums_back!`](#ComposableRecurrences._window_sums_back!)
- [`ComposableRecurrences._window_sums_back_at!`](#ComposableRecurrences._window_sums_back_at!)
- [`ComposableRecurrences._windows`](#ComposableRecurrences._windows)
- [`ComposableRecurrences.depth`](#ComposableRecurrences.depth)
- [`ComposableRecurrences.each!`](#ComposableRecurrences.each!)
- [`ComposableRecurrences.forward`](#ComposableRecurrences.forward)
- [`ComposableRecurrences.ispointwise`](#ComposableRecurrences.ispointwise)
- [`ComposableRecurrences.param_eltype`](#ComposableRecurrences.param_eltype)
- [`ComposableRecurrences.uses_adjoint`](#ComposableRecurrences.uses_adjoint)

## Internal API

ComposableRecurrences.Local

```julia
struct Local
```

The role of a map's local derivative at one entry: the partial derivatives of a [`Derived`](/lib/public#ComposableRecurrences.Derived) map or a [`ComposableRecurrences.Transform`](/lib/public#ComposableRecurrences.Transform) map at its arguments, given its value there.

For a map $y = f(x_1, \dots, x_n)$ of scalars, `pullback!(grads, f, Local(), y, x...)` returns the partial derivatives

$$\left(\frac{\partial f}{\partial x_1}, \dots,
\frac{\partial f}{\partial x_n}\right),$$

one per argument and shaped as it is: a `Transform` map `f(v, θ)` with a tuple or NamedTuple `θ` returns `(∂f/∂v, ∂f/∂θ)`, the second shaped as `θ`. `y` is the map's value there, from the forward pass. `grads` holds no cotangents for this role. The operators look for the method at the types of the arguments they pass, so it should accept any `Real` arguments. Without one the partials come from a local forward-mode derivative. The package's rules for `min` and `max` give the first argument the cotangent on a tie, so a tie can differ from `ForwardDiff`'s convention, which also varies between its versions.

**Examples**

```julia
using ComposableRecurrences
CR = ComposableRecurrences
# A logistic hazard of the sum of its arguments, whose derivative reads its
# value.
struct LogisticSum end
(::LogisticSum)(a, b) = inv(1 + exp(-(a + b)))
function CR.pullback!(grads, ::LogisticSum, ::CR.Local, y, a, b)
    d = y * (1 - y)
    return d, d
end
h = CR.Derived(LogisticSum(), [-2.0, -1.0], 0.5)
cdf = TimeVarying(1 - CR.Survival(h), CR.Primary())
round.(CR.kernel_weights(cdf, 1); digits = 3)

# output

2×1 Matrix{Float64}:
 0.182
 0.491
```

---

**Fields**

ComposableRecurrences.Run

```julia
struct Run
```

The role of an operator's whole call, `forward(op, Run(), args...; kwargs...)`, which returns `(y, cache)`; calling the operator lowers to it.

For inputs $u$ (the call's arguments and the operator's fields) it computes the output over the call's times $t = t_0, \dots, t_1$,

$$y = f_{\mathrm{op}}(u), \qquad y = (y_{t_0}, \dots, y_{t_1}),$$

with $f_{\mathrm{op}}$ the maths of the operator, a [`Recurrence`](/lib/public#ComposableRecurrences.Recurrence) or a [`Convolution`](/lib/public#ComposableRecurrences.Convolution); `cache` holds what the reverse pass needs, such as the [`ComposableRecurrences.State`](/lib/public#ComposableRecurrences.State). It is the role an operator is asked about, as in `uses_adjoint(op, Run())` and `PieceInterface` with `role = Run()`.

**Examples**

```julia
using ComposableRecurrences
CR = ComposableRecurrences
r = Recurrence([0.5, 0.5])
y, cache = CR.forward(r, CR.Run(), fill(1.1, 4); history = ones(2))
round.(y; digits = 3)

# output

4-element Vector{Float64}:
 1.1
 1.155
 1.24
 1.317
```

---

**Fields**

ComposableRecurrences.TRACED_MIN_STRATA

```julia
TRACED_MIN_STRATA
```

The fewest strata at which a loop of a traced call runs as one kernel.

A traced call runs each step's loop over `S` strata as one kernel when `S` is at least this, so its program does not grow with the strata. A shorter loop is written out, one block a stratum. Its program grows with `S`, but on the CPU its forward pass runs faster than a kernel launch each step. The default, 32, is measured on the CPU. From there a kernel runs gradients faster and compiles them faster, while a written-out loop still runs the forward pass faster. A model that mostly runs forward can raise it. On a GPU, where a launch costs less, a lower value may run faster. Set it with `with`, as for [`EXECUTOR`](/lib/public#ComposableRecurrences.EXECUTOR).

**Examples**

```julia
using ComposableRecurrences
using Base.ScopedValues: with
const CR = ComposableRecurrences
with(CR.TRACED_MIN_STRATA => 8) do
    CR.TRACED_MIN_STRATA[]
end

# output

8
```

ComposableRecurrences._add_hazard!

```julia
_add_hazard!(h̄, h, sc, v, k, i, τ, l) -> Any

```

Add `v` to the cotangent of a `Survival`'s hazard at an entry, from its kept partials where `sc` holds them.

ComposableRecurrences._add_table!

```julia
_add_table!(t̄, _::AbstractMatrix, v, k, i, τ) -> Any

```

Add `v` to the cotangent `t̄` of the entry of table `t` on lag index `i` of cohort `τ`, for stratum `k` where it has a strata axis.

ComposableRecurrences._add_value!

```julia
_add_value!(x̄, x::Real, sc, v, k, i, τ, l, b) -> Any

```

Add `v` to the cotangent of a coefficient's value at an entry, through its mirror `x̄`; a `Survival` adds it to its scratch.

ComposableRecurrences._add_value_partials!

```julia
_add_value_partials!(
    x̄,
    x::ComposableRecurrences.Derived{F, A},
    sc,
    v,
    ∂,
    k,
    i,
    τ,
    l,
    b
) -> Any

```

Add `v` times each partial in `∂` of a `Derived` map at an entry to the cotangent of its argument, through the mirror `x̄`.

ComposableRecurrences._alloc

```julia
_alloc(_::Type{T}, dims::Int64...) -> Any

```

Return a scratch buffer of element type `T` and size `dims`, its entries written before they are read.

ComposableRecurrences._any_delays

```julia
_any_delays(_::Type{Tuple{}}) -> Bool

```

Return whether any kernel type in tuple type `G` holds delays.

ComposableRecurrences._applied

```julia
_applied(lin, gain, at, v, ρ, L) -> Any

```

Return `M(ρ) v`, from a step from the exponential history of `v`.

ComposableRecurrences._applied_at

```julia
_applied_at(lin, gain, at, v, ρ, L, _::Nothing) -> Any

```

Return `M(ρ) v` times `exp(-s)`.

ComposableRecurrences._array

```julia
_array(x::AbstractArray) -> AbstractArray

```

Return the array under any wrappers.

ComposableRecurrences._back_block!

```julia
_back_block!(x̄, x, sc, W̄, τ0, nb, o, last)

```

Take the block's weight cotangents `W̄` back to the mirror `x̄` of coefficient `x`.

ComposableRecurrences._back_scratch

```julia
_back_scratch(sc) -> Any

```

Return scratch `sc` for the reverse pass, with its cotangents allocated and its values and hazards shared.

ComposableRecurrences._block!

```julia
_block!(x, sc, τ0, nb, o, last)

```

Fill the scratch `sc` of every `Survival` and lag map in `x` for the `nb` cohorts from `τ0`, inner ones first.

ComposableRecurrences._block_args!

```julia
_block_args!(_::Tuple{}, _::Tuple{}, τ0, nb, o, last)

```

Fill the scratch of each argument in `args`, with its scratch in `sc`, for the block.

ComposableRecurrences._block_back!

```julia
_block_back!(x̄, x, sc, τ0, nb, o, last)

```

Take the cotangents in scratch `sc` of the block's values back to the mirror `x̄` of coefficient `x`, clearing them for the next block.

ComposableRecurrences._block_back_args!

```julia
_block_back_args!(
    _::Tuple{},
    _::Tuple{},
    _::Tuple{},
    τ0,
    nb,
    o,
    last
)

```

Take each argument's cotangents in its scratch in `sc` back to its mirror in `ā`, for the block.

ComposableRecurrences._block_size

```julia
_block_size(x, n, _::Val{keep}) -> Any

```

Return the cohorts per block: all `n` when `keep` is true and `x` keeps its fill, else `_BLOCK`.

ComposableRecurrences._bmax

```julia
_bmax(τ0, nb, i, o, last) -> Any

```

Return how many of the `nb` cohorts from `τ0`, the first ones, have their weight on lag index `i` (lags from `o`) land by `last`.

ComposableRecurrences._bordered

```julia
_bordered(A, b) -> Any

```

Return the matrix `[A b; 1ᵀ 0]`.

ComposableRecurrences._by_cohort

```julia
_by_cohort(k) -> Bool

```

Return whether a kernel reads some lag from the column of its cohort's time.

ComposableRecurrences._capped_exp

```julia
_capped_exp(x, top) -> Any

```

Return `exp(x)` with `x` held at most at `top`, which `_exp_top` gives, so that a zero weight times it is zero where `exp(x)` would overflow. The cut is on the argument, so that a reverse pass never meets an overflow. A NaN stays NaN.

ComposableRecurrences._chain_masses

```julia
_chain_masses(ms::Tuple{Any}, lags) -> Any

```

Return the first `lags` masses of the convolution of the masses `ms` of a chain's links.

ComposableRecurrences._check_argument

```julia
_check_argument(
    x::Union{ComposableRecurrences.LagMap, Real, ComposableRecurrences.Derived, PerStratum{<:AbstractVecOrMat{<:Number}}, ComposableRecurrences.Survival, TimeVarying{<:Any, <:Union{PerStratum{<:AbstractMatrix{<:Number}}, ComposableRecurrences._Piecewise{<:Union{PerStratum{<:AbstractMatrix{<:Number}}, AbstractVector{<:Number}}}, AbstractVector{<:Number}}}, AbstractVector{<:Number}}
)

```

Check `x` as an argument of a `Derived`: a kernel coefficient, or else a modifier parameter.

ComposableRecurrences._check_coef_times

```julia
_check_coef_times(x, n, last)

```

Check that each time-varying coefficient in `x` covers the cohorts up to `n` and the times up to `last` that the weights read.

ComposableRecurrences._check_coefficient

```julia
_check_coefficient(
    x::Union{PerStratum{<:AbstractVecOrMat{<:Number}}, TimeVarying{<:Any, <:Union{PerStratum{<:AbstractMatrix{<:Number}}, ComposableRecurrences._Piecewise{<:Union{PerStratum{<:AbstractMatrix{<:Number}}, AbstractVector{<:Number}}}, AbstractVector{<:Number}}}, AbstractVector{<:Number}}
)

```

Throw an error unless `x` is a coefficient a computed kernel reads, with real entries and one-based axes for an array.

ComposableRecurrences._check_growth_at

```julia
_check_growth_at(kernel, at)

```

Throw an `ArgumentError` when the step at `at` reads a cohort before time 1 of a kernel indexed by cohort (`Primary()` or computed).

ComposableRecurrences._check_kernel_args

```julia
_check_kernel_args(x)

```

Check that every argument of computed kernel `x` is a coefficient it reads.

ComposableRecurrences._check_lag_map

```julia
_check_lag_map(x)

```

Throw an error unless `x` is a computed kernel, or a kernel's weights with real entries, which are what a lag map takes.

ComposableRecurrences._check_lag_times

```julia
_check_lag_times(x, n, o)

```

Check that the coefficients a total in `x` reads cover every lag of each cohort: for lags from `o`, the times up to `n + L - 1 + o`.

ComposableRecurrences._check_lags

```julia
_check_lags(lags, origin)

```

Throw an error unless `lags` is an integer above `origin`, the first lag of the operator's kernel.

ComposableRecurrences._check_no_delays

```julia
_check_no_delays(kernel)

```

Throw an error when `kernel` holds delays, since they need `lags` to become masses.

ComposableRecurrences._check_no_step

```julia
_check_no_step(width)

```

Throw an error unless `width` is one, since it has meaning only where `lags` turns delays into masses.

ComposableRecurrences._check_reach

```julia
_check_reach(ρ0, lin, at, L, S)

```

Throw an `ArgumentError` unless every stratum of `lin` reaches every other.

ComposableRecurrences._check_reversed_record

```julia
_check_reversed_record(_::Val{false})

```

Throw an `ArgumentError` when a reversed call's `record` asks for `Resume()`.

ComposableRecurrences._check_reversed_tail

```julia
_check_reversed_tail(kernel, tail)

```

Throw an `ArgumentError` when a `Primary()` kernel is given a tail.

ComposableRecurrences._check_route_kernel

```julia
_check_route_kernel(g)

```

Check a route's kernel `g`, which may hold delays until the operator is built with `lags`, and reject routes given as a kernel.

ComposableRecurrences._check_step

```julia
_check_step(width)

```

Throw an error unless `width`, the width of a lag in a delay's own unit, is a positive number.

ComposableRecurrences._check_transpose

```julia
_check_transpose(
    kernel,
    x,
    tail,
    start,
    stop
) -> NTuple{5, Any}

```

Check a transposed call's arguments and return the buffer eltype, the strata, the series length, the last output time and the last series time read.

ComposableRecurrences._check_transposed_times

```julia
_check_transposed_times(kernel, stop, last) -> Any

```

Check that the kernel has a column for every time a transposed call reads.

ComposableRecurrences._coef_array

```julia
_coef_array(x) -> Any

```

Return the first array coefficient `x` reads, or `nothing`; on a device, the weights and the walks' scratch are allocated like it.

ComposableRecurrences._coef_lags

```julia
_coef_lags(x) -> Any

```

Return the number of lags coefficient `x` sets, `0` for none.

ComposableRecurrences._coef_strata

```julia
_coef_strata(x) -> Any

```

Return the number of strata coefficient `x` sets, `0` for none.

ComposableRecurrences._coefficient_error

```julia
_coefficient_error(x)

```

Throw the error that `x` is not a coefficient a computed kernel reads.

ComposableRecurrences._cohort_item

```julia
_cohort_item(j, nk) -> Tuple{Any, Any}

```

Return stratum `k` and cohort `τ` of item `j`, with `nk` strata per cohort.

ComposableRecurrences._colrange

```julia
_colrange(g::ComposableRecurrences._Ragged, τ) -> Any

```

Return the range of `g.values` that holds column `τ`.

ComposableRecurrences._column_eltype

```julia
_column_eltype(ks) -> Any

```

Return the eltype of the columns `ks`, promoted over them when their type is not concrete.

ComposableRecurrences._column_mirror

```julia
_column_mirror(
    m,
    g::ComposableRecurrences._Ragged,
    τ
) -> Any

```

Return column `τ` of the mirror `m` of a column-form kernel's storage, or `nothing` without one.

ComposableRecurrences._colview

```julia
_colview(g::ComposableRecurrences._Ragged, τ) -> Any

```

Return column `τ` of a column-form kernel.

ComposableRecurrences._continuous_masses

```julia
_continuous_masses(d, lags; kwargs...) -> Any

```

Return the masses of continuous delay `d`, which an extension that makes the censoring choice provides; until it loads, throw an error.

ComposableRecurrences._convolve_masses

```julia
_convolve_masses(a, b, lags) -> Any

```

Return the full linear convolution of `a` and `b` on lags `0` to `lags - 1`, taking only the products of entries that both exist.

ComposableRecurrences._convolve_masses!

```julia
_convolve_masses!(
    c::AbstractVector{<:Union{Float16, Float32, Float64}},
    a,
    b
) -> AbstractVector{<:Union{Float16, Float32, Float64}}

```

Add the linear convolution of `a` and `b` on the lags of `c` into `c` and return it.

ComposableRecurrences._convolve_masses_back!

```julia
_convolve_masses_back!(ā, b̄, c̄, a, b)

```

Add the cotangents of `a` and `b` from the cotangent `c̄` of their convolution into `ā` and `b̄`, either of which may be `nothing`, leaving `c̄` unchanged.

ComposableRecurrences._copied

```julia
_copied(x) -> Any

```

Return the kernel or coupling `x` with its float arrays copied.

ComposableRecurrences._correlate_masses!

```julia
_correlate_masses!(x̄, c̄, y) -> Any

```

Add the correlation of the cotangent `c̄` with `y` into `x̄`, the cotangent of the convolution's other factor, and return `x̄`.

ComposableRecurrences._cotangent_column

```julia
_cotangent_column(P::AbstractVector, j) -> AbstractVector

```

Return column `j` of the cotangent buffer `P`, or `P` when it has one column.

ComposableRecurrences._cut

```julia
_cut(a, lags) -> Any

```

Return the masses of `a` on lags `0` to `lags - 1`, with zeros past its end.

ComposableRecurrences._day_values

```julia
_day_values(x::Number, y, τ0, n) -> Number

```

Return parameter `x` over the `n` times from `τ0`, in the layout of `y`.

ComposableRecurrences._delay_kernel

```julia
_delay_kernel(kernel, lags, origin, width) -> Any

```

Return `kernel` with its delays turned into masses from lag `origin`, throwing an error for a bad `lags` or `width` or a kernel with no delays.

ComposableRecurrences._dense_coef

```julia
_dense_coef(x, last) -> ComposableRecurrences.Survival

```

Return coefficient `x` with any change points made dense over the times `1:last`.

ComposableRecurrences._dense_kernel

```julia
_dense_kernel(
    K::AbstractMatrix
) -> TimeVarying{ComposableRecurrences.Primary, A} where A<:(AbstractMatrix)

```

Return the dense kernel of weights array `K`.

ComposableRecurrences._dense_mirror

```julia
_dense_mirror(_::Nothing)

```

Return the mirror of a dense kernel from the cotangent `K̄` of its weights array.

ComposableRecurrences._dense_mirror_of

```julia
_dense_mirror_of(
    x̄,
    x,
    last
) -> Union{Nothing, NamedTuple{(:hazard,), <:Tuple{Any}}}

```

Return the mirror of coefficient `x` made dense over the times `1:last`, from its mirror `x̄`.

ComposableRecurrences._dense_walk_back!

```julia
_dense_walk_back!(x̄, x, K̄, o, last, sc)

```

Take the cotangent `K̄` of the weights back to the mirror `x̄` of coefficients `x` with change points made dense.

ComposableRecurrences._dense_weights_back!

```julia
_dense_weights_back!(x̄, x, K̄, o, last, sc)

```

Take the cotangent `K̄` of the weights back to the mirror `x̄` of coefficients `x` with change points made dense, with the forward scratch `sc`.

ComposableRecurrences._densified

```julia
_densified(
    k::TimeVarying{ComposableRecurrences.Primary, <:Union{ComposableRecurrences.LagMap, ComposableRecurrences.Derived, ComposableRecurrences.Survival}},
    last
) -> TimeVarying{ComposableRecurrences.Primary}

```

Return computed kernel `k` with its coefficients given by change points made dense over the times `1:last`, or `k` when it has none.

ComposableRecurrences._densified_mirror

```julia
_densified_mirror(
    x̄,
    k::TimeVarying{ComposableRecurrences.Primary, <:Union{ComposableRecurrences.LagMap, ComposableRecurrences.Derived, ComposableRecurrences.Survival}},
    last
) -> Any

```

Return the mirror of the dense coefficients from the mirror `x̄` of the kernel's coefficients: a zero array for each made dense, and the coefficient's own mirror elsewhere.

ComposableRecurrences._derivative_steps

```julia
_derivative_steps(_::Type{T}) -> Int64

```

Return the number of steps from a fixed value that give a number of type `T` the derivatives it carries.

ComposableRecurrences._descaled

```julia
_descaled(x, s) -> Any

```

Return `x` times `exp(-s)`, which is `x` when `s` is zero.

ComposableRecurrences._device_fill

```julia
_device_fill(
    x,
    like,
    _::Type{Tp},
    ns,
    L,
    n,
    o,
    last
) -> Tuple{Any, Nothing}

```

Return the weights of coefficients `x`, filled on the device of array `like`, and no scratch.

ComposableRecurrences._device_ints

```julia
_device_ints(like, v) -> Any

```

Return the integers `v` copied into an array on the device of `like`.

ComposableRecurrences._device_lag_map_error

```julia
_device_lag_map_error()

```

Throw the error that a kernel with a lag map fills only on the host.

ComposableRecurrences._device_route_kernels

```julia
_device_route_kernels(_::Tuple{}) -> Bool

```

Return whether every route kernel in `gs` is a fixed kernel.

ComposableRecurrences._device_routes

```julia
_device_routes(_::Tuple{}) -> Bool

```

Return whether every route coupling in `Cs` is a matrix on the device.

ComposableRecurrences._device_walk_scratch

```julia
_device_walk_scratch(x, _::Type, L, m, like) -> Any

```

Return the walk scratch for `m` blocks of walks of `L` lags on the device of array `like`, or `nothing` where `x` holds no `Survival`.

ComposableRecurrences._device_weights_back!

```julia
_device_weights_back!(x̄, x, K̄, o, last)

```

Take the cotangent `K̄` of the weights back to the mirror `x̄` on the device, walking each cohort again in blocks.

ComposableRecurrences._device_window_sums

```julia
_device_window_sums(
    op::ComposableRecurrences._WindowSums,
    lo,
    hi,
    x
) -> Any

```

Return the window sums of `x` on its device, one kernel index per sum.

ComposableRecurrences._device_window_sums_back!

```julia
_device_window_sums_back!(
    x̄,
    op::ComposableRecurrences._WindowSums,
    lo,
    hi,
    ȳ
) -> Any

```

Add each window's cotangent to `x̄` on its device, one kernel index per time.

ComposableRecurrences._discounted

```julia
_discounted(
    lin,
    gain,
    at,
    v::Number,
    ρ,
    L
) -> Tuple{Any, Any, Any}

```

Return `M(ρ) v`, `-M'(ρ) v` and a log scale `s` from two steps at time `at`: one from the history `v exp(ρ (l - L))` and one from that history times its lags. The first two are the values times `exp(-s)`. `s` is zero unless `exp(-ρ l)` could overflow (see `_overflows`).

ComposableRecurrences._discounted_column

```julia
_discounted_column(lin, gain, at, ρ, L, S, j) -> Any

```

Return column `j` of `M(ρ)`, from a step from stratum `j`'s unit profile.

ComposableRecurrences._discounted_matrix

```julia
_discounted_matrix(
    lin,
    gain,
    at,
    ρ,
    L::Integer,
    S::Integer
) -> Any

```

Return the matrix `M(ρ)`, a column per stratum's unit profile.

ComposableRecurrences._discounted_scaled

```julia
_discounted_scaled(
    lin,
    gain,
    at,
    v::Number,
    ρ,
    L
) -> Tuple{Any, Any, Any}

```

Return the sums of `_discounted` times `exp(-s)` and `s`, from a history scaled the same way and held below the largest float over the lags.

ComposableRecurrences._dominant

```julia
_dominant(M) -> Tuple{Any, Any, Any}
_dominant(M, tol) -> Tuple{Any, Any, Any}

```

Return the largest eigenvalue of a non-negative matrix whose strata all reach each other, with its right and left vectors, each summing to one.

ComposableRecurrences._each_segment

```julia
_each_segment(f, p::ComposableRecurrences._Piecewise, n)

```

Call `f(t, j)` for each time `t` in `1:n` and its segment `j` of change points `p`.

ComposableRecurrences._earlier_lags

```julia
_earlier_lags(
    r::Recurrence{<:ComposableRecurrences._SameDay}
) -> Recurrence

```

Return the recurrence `r` without its weight on lag 0.

ComposableRecurrences._eigen_jacobian

```julia
_eigen_jacobian(lin, gain, at, ρ, v, M, s, L) -> Any

```

Return the inverse Jacobian of `F` at the rate `ρ` and profile `v`, from `M(ρ)` and the log scale `s` of its sums.

ComposableRecurrences._eigen_pair

```julia
_eigen_pair(M) -> NTuple{4, Any}

```

Return the right and left vectors of the largest eigenvalue of `M`, the eigenvalue and the inverse Jacobian of `F` there, with no derivative.

ComposableRecurrences._eigen_step

```julia
_eigen_step(x, lin, gain, at, L, S) -> Tuple{Any, Any}

```

Return the next Newton iterate of the rate on `log λ(ρ)` from `x`, for strata that mix.

ComposableRecurrences._eigen_step_scaled

```julia
_eigen_step_scaled(
    x,
    lin,
    gain,
    at,
    L,
    S,
    s
) -> Tuple{Any, Any}

```

Return the Newton iterate from the matrix scaled by `exp(-s)`, and again by its largest entry so that adding the identity in the power iteration leaves the eigenvector as it was.

ComposableRecurrences._entry_peak

```julia
_entry_peak(M) -> Any

```

Return the largest entry of `M` with no derivative, or one when it has no positive, finite entry.

ComposableRecurrences._exp_top

```julia
_exp_top(s, n) -> Any

```

Return the largest argument of `exp` for sums of `n` terms in the float type of `s`, that leaves room to weight and add the terms.

ComposableRecurrences._fill_block!

```julia
_fill_block!(W, x, sc, τ0, nb, o, last) -> Any

```

Fill the block's weights into `W` (cohorts × lags × strata) and return `W`.

ComposableRecurrences._fill_cohort!

```julia
_fill_cohort!(j, K, x, o, last, nk)

```

Fill the weights in `K` of item `j`, one stratum of one cohort, by walking its lags.

ComposableRecurrences._fill_kernel

```julia
_fill_kernel(
    kernel::TimeVarying{ComposableRecurrences.Primary, <:Union{ComposableRecurrences.LagMap, ComposableRecurrences.Derived, ComposableRecurrences.Survival}},
    o,
    n,
    last
) -> Tuple{Any, Any}
_fill_kernel(
    kernel::TimeVarying{ComposableRecurrences.Primary, <:Union{ComposableRecurrences.LagMap, ComposableRecurrences.Derived, ComposableRecurrences.Survival}},
    o,
    n,
    last,
    keep::Val
) -> Tuple{Any, Any}

```

Return the weights of `kernel` for `n` cohorts, lags from `o` and times up to `last`, with the scratch its reverse pass reads.

ComposableRecurrences._first_known

```julia
_first_known(_::Tuple{})

```

Return the first entry of tuple `a` that is not `nothing`, or `nothing` when there is none.

ComposableRecurrences._first_mirror

```julia
_first_mirror(_::Nothing)

```

Return the first of the argument mirrors `ā`, or `nothing` when there are none.

ComposableRecurrences._fixed

```julia
_fixed(x::Number) -> Any

```

Return the value of `x` with no derivative.

ComposableRecurrences._flip

```julia
_flip(
    x::Union{Nothing, AbstractString, Function, Number, Symbol, Val, AbstractArray, Type, LinearAlgebra.UniformScaling},
    w
) -> Union{Nothing, AbstractString, Function, Number, Symbol, Val, AbstractArray, Type, LinearAlgebra.UniformScaling}

```

Return `x` with every `TimeVarying` array it holds read at its columns `w`, last first.

ComposableRecurrences._flip_array

```julia
_flip_array(A::AbstractArray, w) -> Any

```

Return the columns `w` of an array over time, last first, all of them when `w` is left out.

ComposableRecurrences._flip_input

```julia
_flip_input(x::AbstractVecOrMat, w) -> Any

```

Return a call's `gain` or `add` on the reversed axis: an array is over time, and anything else is a parameter, read as the operator's are.

ComposableRecurrences._flip_tail

```julia
_flip_tail(
    tail::Union{Nothing, Number}
) -> Union{Nothing, Number}

```

Return the outputs after `stop`, nearest last, as the history of the run.

ComposableRecurrences._fold!

```julia
_fold!(x̄, x, x̄d) -> Any

```

Sum the dense cotangents `x̄d` of coefficient `x` onto the mirrors `x̄` of its values given by change points.

ComposableRecurrences._fold_dense!

```julia
_fold_dense!(
    x̄,
    k::TimeVarying{ComposableRecurrences.Primary, <:Union{ComposableRecurrences.LagMap, ComposableRecurrences.Derived, ComposableRecurrences.Survival}},
    x̄d
)

```

Sum each dense cotangent in `x̄d` onto the value of its time's segment in the mirror `x̄`.

ComposableRecurrences._fold_one

```julia
_fold_one(C, g, R, J) -> Tuple{Any, Any}

```

Return a lone route's kernel `g` and coupling `C`, or `(R, J)` when `g` is itself pairwise.

ComposableRecurrences._fold_routes

```julia
_fold_routes(
    Cs,
    gs,
    R,
    J
) -> Tuple{AbstractVector, LinearAlgebra.UniformScaling}

```

Return the kernel and coupling that routes with couplings `Cs` and kernels `gs` fold to, or `(R, J)` when they do not fold.

ComposableRecurrences._fold_values!

```julia
_fold_values!(V̄, D̄::AbstractVector, p)

```

Add each time's dense cotangent in `D̄` to the cotangent `V̄` of its segment's value in change points `p`.

ComposableRecurrences._gather_outputs!

```julia
_gather_outputs!(_::Nothing, H̄, D)

```

Add the cotangents of the buffer rows after the history to the outputs' cotangent `ȳ`.

ComposableRecurrences._given

```julia
_given(x) -> Any

```

Return the argument `x` of a constructor or call, not inferred as a constant when it holds an array.

ComposableRecurrences._growth

```julia
_growth(
    _::Type,
    lin,
    gain,
    at
) -> NamedTuple{(:rate, :profile), <:Tuple{Any, Any}}

```

Return the rate and profile of `growth` for the linear recurrence `lin`.

ComposableRecurrences._growth_core

```julia
_growth_core(
    r::Recurrence,
    x
) -> Recurrence{K, LinearAlgebra.UniformScaling{T}, Tuple{}, nothing} where {K<:(AbstractVector{<:Number}), T<:Number}

```

Return the recurrence with the kernel and coupling of `r` and no modifiers, for a solve with the gain or rate `x`.

ComposableRecurrences._growth_float

```julia
_growth_float(lin, xs...) -> Any

```

Return the float type of the parameters of the kernel, coupling and `xs`.

ComposableRecurrences._growth_gain

```julia
_growth_gain(
    _::Val{false},
    _::Val{false},
    lin,
    rate,
    at
) -> Any

```

Return the scale of the gain at which `lin` grows at `rate`, as `growth_gain` does.

ComposableRecurrences._growth_history

```julia
_growth_history(v, ρ, L, _::Nothing) -> Any

```

Return the history of `v` over `L` steps at rate `ρ` times `exp(-s)`, held below the largest float.

ComposableRecurrences._growth_root

```julia
_growth_root(
    _::Val{false},
    stratified,
    lin,
    gain,
    at
) -> Any

```

Return the root rate with no derivative, and for strata that mix also its profile and the inverse Jacobian there.

ComposableRecurrences._growth_separate

```julia
_growth_separate(
    lin,
    gain,
    at
) -> NamedTuple{(:rate, :profile), <:Tuple{Any, Bool}}

```

Return `(; rate, profile)` for strata that do not mix, each solved as a series.

ComposableRecurrences._growth_solve

```julia
_growth_solve(
    lin,
    gain,
    at
) -> NamedTuple{(:rate, :profile), <:Tuple{Any, Any}}

```

Return the rate and profile: the root found with no derivative, then one Newton step from it.

ComposableRecurrences._growth_start

```julia
_growth_start(lin, gain, at, v, L) -> Any

```

Return where Newton starts: the first step from zero, which for one series with a kernel vector is `log(γ Σ g) / l̄` and needs no exponential.

ComposableRecurrences._growth_step

```julia
_growth_step(
    _::Val{false},
    _::Val{false},
    lin,
    gain,
    at,
    ρ
) -> NamedTuple{(:rate, :profile), <:Tuple{Any, Bool}}

```

Return `(; rate, profile)` after the Newton steps from the root `ρ` that carry its derivatives.

ComposableRecurrences._growth_strata

```julia
_growth_strata(r::Recurrence, xs...) -> Any

```

Return the number of strata, from the first of `xs`, the kernel and the coupling that has a row per stratum.

ComposableRecurrences._growth_tol

```julia
_growth_tol(ρ) -> Any

```

Return the tolerance of the root, the square root of the precision of the float type of `ρ`.

ComposableRecurrences._has_delays

```julia
_has_delays(_::Type{T}) -> Any

```

Return whether a kernel of type `T` holds delays.

ComposableRecurrences._has_negative

```julia
_has_negative(k, at) -> Any

```

Return whether kernel `k` has a negative weight larger than rounding, at any time, or up to time `at` where its weights are computed.

ComposableRecurrences._has_pieces

```julia
_has_pieces(x) -> Any

```

Return whether coefficient `x` holds a coefficient given by change points, fixed at compile time from its type.

ComposableRecurrences._has_strata

```julia
_has_strata(x) -> Val{true}

```

Return whether `x` has a row per stratum, as a `Val` read from its type.

ComposableRecurrences._hazard_mass

```julia
_hazard_mass(
    x::ComposableRecurrences.Increments{<:ComposableRecurrences.Derived{typeof(-), <:Tuple{Number, ComposableRecurrences.Survival}}},
    η,
    prev,
    i
) -> Any

```

Return the mass at lag index `i` from the hazard `η` there and the survival `prev` before it.

ComposableRecurrences._hazard_partials

```julia
_hazard_partials(h, _::Type, dims, keep) -> Any

```

Return an array of size `dims` that keeps the partials of a costly hazard map `h` when every walk is kept, else `nothing`.

ComposableRecurrences._history_lags

```julia
_history_lags(L) -> Any

```

Return the lag each column of an `L`-step history holds at the step after it.

ComposableRecurrences._imax

```julia
_imax(τ, L, o, last) -> Any

```

Return the last lag index of cohort `τ` whose weight lands by `last`, for lags from `o`.

ComposableRecurrences._in_time_order

```julia
_in_time_order(y::AbstractArray) -> Any

```

Return the outputs of a reversed run, or a tuple or named tuple of them, in time order.

ComposableRecurrences._in_unit

```julia
_in_unit(x) -> Any

```

Return `x`, or NaN when its value is below 0 or above 1 by more than rounding.

ComposableRecurrences._increments_axpy!

```julia
_increments_axpy!(Y, k, r, t, k0, τ, i0, imax, a) -> Any

```

Add `u_i a` to `Y[r + i, k]` over lag indices `i0:imax`, with `u` the increments of table `t` for cohort `τ`, and return `Y`.

ComposableRecurrences._increments_dot

```julia
_increments_dot(t, k0, τ, i0, imax, Ȳ, k, r) -> Any

```

Return `Σ_i u_i Ȳ[r + i, k]` over lag indices `i0:imax`, with `u` the increments of table `t` for cohort `τ`.

ComposableRecurrences._inner_last

```julia
_inner_last(
    _::ComposableRecurrences.Increments,
    τ0,
    nb,
    L,
    o,
    last
) -> Any

```

Return the last time lag map `x` reads the kernel inside at for the `nb` cohorts from `τ0`.

ComposableRecurrences._inner_span

```julia
_inner_span(
    _::ComposableRecurrences.Increments,
    last
) -> Any

```

Return the last time lag map `x` reads the kernel inside at: a total reads every lag of the last cohort, one step on for a recurrence's offset.

ComposableRecurrences._inverse

```julia
_inverse(J) -> Any

```

Return the inverse of `J`, or NaN entries when `J` is not finite, where a factorisation would throw.

ComposableRecurrences._inverse_or_zero

```julia
_inverse_or_zero(J) -> Any

```

Return the inverse of `J`, or zeros when it has none.

ComposableRecurrences._is_masses

```julia
_is_masses(_::Type{H}) -> Bool

```

Return whether a link of type `H` is a vector of masses: a vector of real numbers, or of a number type that stands for one and adds a method.

ComposableRecurrences._isdelay

```julia
_isdelay(_::Type{T}) -> Bool

```

Return whether type `T` is a delay: not an array, and with a `delay_masses` method.

ComposableRecurrences._iterate_until

```julia
_iterate_until(
    step,
    done,
    x::Tuple,
    n::Integer,
    args...
) -> Tuple{Any, Any}

```

Apply `x ← step(x, args...)` until `done(x, args...)`, at most `n` times, and return `x` and whether it was done.

ComposableRecurrences._joined

```julia
_joined(f, _::Tuple{}, what) -> Int64

```

Return the count that `f` gives the arguments `args` of a `Derived`, throwing an error when two nonzero counts of `what` differ.

ComposableRecurrences._keeps_fill

```julia
_keeps_fill(x) -> Any

```

Return whether the fill of coefficient `x` is kept for the reverse pass, a costly map without a lag map, fixed at compile time from its type.

ComposableRecurrences._keeps_fill_type

```julia
_keeps_fill_type(_::Type) -> Union{Missing, Bool}

```

Return whether a coefficient of type `T` has a map other than `+`, `-`, `*` and `/`, from the type.

ComposableRecurrences._kernel_rows

```julia
_kernel_rows(k) -> Any

```

Return the number of strata a kernel has rows for, or `nothing`.

ComposableRecurrences._kernel_strata

```julia
_kernel_strata(k) -> Any

```

Return whether a kernel has a row per stratum, as a `Val` read from its type.

ComposableRecurrences._lag_axis

```julia
_lag_axis(W::AbstractArray{<:Any, 3}) -> Any

```

Return the lag axis of a block of weights `W`.

ComposableRecurrences._lag_map!

```julia
_lag_map!(
    w,
    _::ComposableRecurrences.Increments,
    u,
    n
) -> Any

```

Write the weights of lags `1:n` from the values `u` of the kernel inside the lag map into `w` and return `w`.

ComposableRecurrences._lag_map_back!

```julia
_lag_map_back!(
    ū,
    _::ComposableRecurrences.Increments,
    w̄,
    u,
    n
) -> Any

```

Write the cotangents `ū` of the values inside from the cotangents `w̄` of the weights, where `ū` may be `w̄`, and return `ū`.

ComposableRecurrences._lag_mapped

```julia
_lag_mapped(x) -> Any

```

Return whether coefficient `x` holds a lag map, fixed at compile time from its type.

ComposableRecurrences._lag_mapped_type

```julia
_lag_mapped_type(_::Type) -> Bool

```

Return whether a coefficient of type `T` holds a lag map, from the type.

ComposableRecurrences._lag_sums

```julia
_lag_sums(k::AbstractVector, ρ, j) -> Tuple{Any, Any}

```

Return the sum of stratum `j`'s kernel discounted at `ρ`, and the same weighted by its lags.

ComposableRecurrences._lagged

```julia
_lagged(lin, gain, at, v, ρ, L) -> Any

```

Return `-M'(ρ) v`, from a step from the exponential history of `v` times its lags.

ComposableRecurrences._lagged_at

```julia
_lagged_at(lin, gain, at, v, ρ, L, _::Nothing) -> Any

```

Return `-M'(ρ) v` times `exp(-s)`.

ComposableRecurrences._largest_change

```julia
_largest_change(w, v) -> Any

```

Return the largest change between the values of `v` and `w`, with no derivative.

ComposableRecurrences._largest_eigenvalue

```julia
_largest_eigenvalue(M) -> Any

```

Return the largest eigenvalue of `M`, with its derivatives.

ComposableRecurrences._link_masses

```julia
_link_masses(
    k::AbstractVector,
    lags,
    width
) -> AbstractVector

```

Return the masses of chain link `d`: a vector as it is, whatever its length, or a delay's masses, checked to have `lags` entries.

ComposableRecurrences._links

```julia
_links(_::Type{Tuple{}}) -> Bool

```

Return whether each link of tuple type `T` is a vector of masses or a delay.

ComposableRecurrences._load_outputs!

```julia
_load_outputs!(
    H,
    y::AbstractVector,
    D
) -> GPUArraysCore.AnyGPUArray

```

Write the outputs `y` into the buffer rows after the history.

ComposableRecurrences._log_scale

```julia
_log_scale(lin, ρ, at, n) -> Any

```

Return the logarithm of the sum `Σ k_l exp(-ρ l)` that the step at `at` gives, the largest over strata for one rate and one for each stratum for a vector of them, with no derivative. It is zero where no weight is positive.

The search halves the range of `-ρ l` until its ends, one where the sum is positive and one where it underflows to zero, are closer than the range of the float. A term cut off by `_capped_exp` then had a weight of zero, and the step alone tells the scale of every kernel form.

ComposableRecurrences._log_step

```julia
_log_step(m, d) -> Any

```

Return the Newton step `log(m) m / d` without checking that `m` has a logarithm.

ComposableRecurrences._map_lags

```julia
_map_lags(
    _::ComposableRecurrences.Increments,
    τ,
    L,
    o,
    last
) -> Any

```

Return how many lags of cohort `τ` lag map `x` reads: those whose weights land by `last`, or every lag for a total.

ComposableRecurrences._mass_mirrors

```julia
_mass_mirrors(
    x̄,
    x::ComposableRecurrences.Increments{<:ComposableRecurrences.Derived{typeof(-), <:Tuple{Number, ComposableRecurrences.Survival}}}
) -> Tuple{Any, Any}

```

Return the mirrors of the number and of the survival in the masses' mirror `x̄`, each `nothing` when absent.

ComposableRecurrences._masses

```julia
_masses(d, grid, origin) -> Any

```

Return the masses of `d` from lag `origin`, on the `grid.lags` lags of `grid.width` units each.

ComposableRecurrences._masses_kernel

```julia
_masses_kernel(x, grid, origin) -> Any

```

Return kernel `x` with any delays it holds turned into masses from lag `origin` on `grid`.

ComposableRecurrences._matrix_at

```julia
_matrix_at(lin, gain, at, ρ, L, S, _::Nothing) -> Any

```

Return `M(ρ)` times `exp(-s)`, a column per stratum's unit profile.

ComposableRecurrences._maxlen

```julia
_maxlen(g::ComposableRecurrences._Ragged) -> Any

```

Return the length of the longest column of a column-form kernel.

ComposableRecurrences._mirror_at

```julia
_mirror_at(_::Nothing, τ)

```

Return entry `τ` of the mirror `m`, or `nothing` without one.

ComposableRecurrences._mixed_scale

```julia
_mixed_scale(lin, ρ, L, at, S) -> Any

```

Return the log scale of the sums for strata that mix at `ρ`, or `nothing` when `exp(-ρ l)` cannot overflow.

ComposableRecurrences._mixes

```julia
_mixes(r::Recurrence) -> Any

```

Return whether strata mix, as a `Val` read from the types.

ComposableRecurrences._nan_like

```julia
_nan_like(x::Number) -> Any

```

Return a NaN of the float type of the value of `x`, or an array of them.

ComposableRecurrences._ncols

```julia
_ncols(g::ComposableRecurrences._Ragged) -> Any

```

Return the number of columns of a column-form kernel.

ComposableRecurrences._nested_time_error

```julia
_nested_time_error(x)

```

Throw the `ArgumentError` for a `TimeVarying` that wraps another.

ComposableRecurrences._newton_iterate

```julia
_newton_iterate(ρ::Number, m, d) -> Tuple{Any, Any}

```

Return the Newton iterate `(ρ + Δ, Δ)` from `ρ`, for one series or per stratum.

ComposableRecurrences._newton_pair

```julia
_newton_pair(Jinv, r) -> Any

```

Return the Newton step `J⁻¹ F` on `F = (r, 0)`.

ComposableRecurrences._newton_step

```julia
_newton_step(m::Real, d::Real) -> Any

```

Return the Newton step on `log m(ρ)` from `m` and `d = -m'(ρ)`: NaN where `m` has no logarithm, which ends the solve as a settled step does.

```julia
_newton_step(m, d, s) -> Any

```

Return the Newton step from the sums `m` and `d` that carry the scale `s`.

ComposableRecurrences._no_censoring

```julia
_no_censoring(d)

```

Throw the error that continuous delay `d` has no masses on whole lags until a censoring choice discretises it.

ComposableRecurrences._no_record

```julia
_no_record(sc) -> Any

```

Return scratch `sc` with each `Survival`'s part replaced by one that records nothing.

ComposableRecurrences._no_scale

```julia
_no_scale(ρ::Real) -> Any

```

Return the scale of sums taken as they are: zero in the float type of `ρ`, and `false` for a number type that is not scaled.

ComposableRecurrences._no_walk

```julia
_no_walk(x) -> Any

```

Return the scratch of a walk that records nothing, built inside a kernel.

ComposableRecurrences._one_step

```julia
_one_step(_::Type{T}, ρ, L) -> Any

```

Return whether the steps from the fixed root `ρ` end at the first, as the derivative of `exp(-ρ l)` for the lags up to `L` could overflow in a second.

ComposableRecurrences._over_same_day

```julia
_over_same_day(x, R, w, c) -> Any

```

Return `x / (1 - c R w)`, or the square root of the largest float when `c R w` is one or more, as each case then leads to at least one more on its own day, without end. A zero stays zero and a NaN stays NaN.

ComposableRecurrences._over_time

```julia
_over_time(x) -> Bool

```

Return whether `TimeVarying` can wrap `x`.

ComposableRecurrences._over_time_error

```julia
_over_time_error(x)

```

Throw the `ArgumentError` for a value `TimeVarying` cannot wrap.

ComposableRecurrences._overflows

```julia
_overflows(ρ::Real, L) -> Any

```

Return whether `exp(-ρ l)` for the lags up to `L` is large enough to overflow, or to underflow, in a sum, from the value of `ρ` with no derivative.

ComposableRecurrences._padded

```julia
_padded(x, tail, N) -> Any

```

Return the series and tail joined, with zeros after them up to time `N`.

ComposableRecurrences._pairwise_piecewise

```julia
_pairwise_piecewise(x)

```

Throw the `ArgumentError` for `Pairwise` values given as change points.

ComposableRecurrences._partials_column

```julia
_partials_column(_::Nothing, j)

```

Return column `j` of the kept partials `D`, or `nothing` when none are kept.

ComposableRecurrences._peak_value

```julia
_peak_value(x) -> Any

```

Return the value of `x` with no derivative, for a number that a tape backend tracks as well.

ComposableRecurrences._pieces_type

```julia
_pieces_type(_::Type) -> Bool

```

Return whether a coefficient of type `T` holds a coefficient given by change points, from the type.

ComposableRecurrences._piecewise

```julia
_piecewise(
    ps::AbstractVector{<:Pair}
) -> ComposableRecurrences._Piecewise{_A, Vector{Int64}} where _A

```

Return a `_Piecewise` of the values of `start => value` change points stacked along a new last axis, kernels of different lengths padded with zero weights.

ComposableRecurrences._power_settled

```julia
_power_settled(x, tol) -> Any

```

Return whether the row and column sums of the power iterate `x` moved by at most `tol`.

ComposableRecurrences._power_step

```julia
_power_step(x, tol) -> NTuple{4, Any}

```

Return the next power iterate, the square of the power in `x` rescaled.

ComposableRecurrences._pressure

```julia
_pressure(
    whole::Recurrence,
    route,
    y;
    history,
    start
) -> Any

```

Check the arguments of `pressure` and compute it with `_Pressure`, taking the rule as `route` does.

ComposableRecurrences._pressure_forward

```julia
_pressure_forward(
    r,
    y,
    h,
    τ0,
    keep::Val
) -> Tuple{Any, Union{Nothing, NamedTuple{(:H, :P, :kernel, :h, :τ0, :L, :D, :S, :T), <:Tuple{Any, Any, Any, AbstractVector, Vararg{Any, 5}}}, NamedTuple{(:H, :P, :kernel, :h, :τ0, :L, :D, :S, :T), <:Tuple{Any, Any, Any, AbstractMatrix, Vararg{Any, 5}}}}}

```

Return the pressure of the outputs `y` after the history `h` from time `τ0`, with what the reverse pass needs when `keep` is `Val(true)`.

ComposableRecurrences._pressure_kernel

```julia
_pressure_kernel(
    r::Recurrence,
    route,
    stop
) -> Union{Recurrence{K} where K<:(TimeVarying{ComposableRecurrences.Primary, A} where A<:(AbstractMatrix)), Recurrence{K} where K<:(TimeVarying{ComposableRecurrences.Primary, A} where A<:(PerStratum{A} where A<:(AbstractArray{<:Any, 3})))}

```

Return the recurrence whose kernel the pressure reads up to time `stop`.

ComposableRecurrences._pressure_rule

```julia
_pressure_rule(kernel) -> Bool

```

Return whether `pressure` takes its rule for `kernel`.

ComposableRecurrences._pressure_run

```julia
_pressure_run(
    _::Type{Tp},
    r,
    y,
    h,
    τ0,
    L,
    D,
    S,
    T,
    keep::Val
) -> Union{Tuple{Any, NamedTuple{(:H, :P, :kernel, :h, :τ0, :L, :D, :S, :T), <:NTuple{9, Any}}}, Tuple{Any, Nothing}}

```

Return the pressure at every step, with the buffer and each step's kernel convolutions `P` for the reverse pass when `keep` is `Val(true)`.

ComposableRecurrences._pressure_step!

```julia
_pressure_step!(
    t,
    out,
    P,
    coupling,
    g,
    p,
    q,
    H,
    τ0,
    L,
    D,
    S
)

```

Write step `t`'s pressure on every stratum, read as the run's step reads it, and its kernel convolutions into `P` when the reverse pass keeps them.

ComposableRecurrences._primal_float

```julia
_primal_float(x::Number) -> Any

```

Return the float type of a number or array of numbers, from its value with no derivative, as a type of traced numbers gives it.

ComposableRecurrences._primal_matrix

```julia
_primal_matrix(lin, gain, at, ρ, L, S) -> Tuple{Any, Any}

```

Return `M(ρ)` with no derivative, and the log scale of its sums.

ComposableRecurrences._rate_step

```julia
_rate_step(x, lin, gain, at, v, L) -> Tuple{Any, Any}

```

Return the next Newton iterate of the rate from `x`, for strata that do not mix.

ComposableRecurrences._record!

```julia
_record!(_::ComposableRecurrences._NoRecord, i, s, η)

```

Record survival `s` and hazard `η` at lag index `i` in walk scratch `sc`, unless it records nothing.

ComposableRecurrences._reversed_stop

```julia
_reversed_stop(stop::Integer, gain, add) -> Any

```

Return the last time of a reversed call: `stop` when given, else the length over time of `gain` or `add`.

ComposableRecurrences._root

```julia
_root(ρ::Number, found) -> Any

```

Return the root with no derivative, or NaN when the solve did not settle.

ComposableRecurrences._route_coupling

```julia
_route_coupling(C) -> GPUArrays.AbstractGPUSparseMatrixCSR

```

Return route coupling `C` in the form it is stored, which is `C` itself unless a method for its type says otherwise.

ComposableRecurrences._route_forward!

```julia
_route_forward!(C, w, z, τ) -> Any

```

Write into `w` the pressure that route coupling `C` gives from the route's kernel pressure `z`.

ComposableRecurrences._route_mirrors

```julia
_route_mirrors(_::Nothing, xs) -> Any

```

Return each route's mirror from `x̄s`, or `nothing` for each route in `xs` when no cotangent is carried.

ComposableRecurrences._route_op

```julia
_route_op(r::Recurrence) -> Recurrence

```

Return the recurrence a `NoAdjoint` wraps, or the recurrence itself.

ComposableRecurrences._routes_back!

```julia
_routes_back!(
    _::Tuple{},
    ḡs,
    C̄s,
    Cs,
    gs,
    Ls,
    z,
    z̄,
    p̄,
    H,
    H̄,
    t,
    τ,
    L
)

```

For each route, recompute its convolution `z`, send `p̄` back through its coupling into `z̄`, then through its kernel into its buffer in `kbuf`.

ComposableRecurrences._routes_pressure!

```julia
_routes_pressure!(
    ex,
    p,
    z,
    w,
    _::Tuple{},
    _::Tuple{},
    _::Tuple{},
    H,
    t,
    τ,
    L
)

```

Add each route's coupled pressure at step `t` to `p`, with `z` and `w` as work vectors.

ComposableRecurrences._row

```julia
_row(
    sc::ComposableRecurrences._SurvivalScratch{false},
    k
) -> Int64

```

Return the row of scratch `sc` that stratum `k` reads: `1` without a strata axis, else `k`.

ComposableRecurrences._row_dot

```julia
_row_dot(K, i, x) -> Any

```

Return the dot product of row `i` of `K` with `x`.

ComposableRecurrences._row_route

```julia
_row_route(route, op) -> ComposableRecurrences.NoAdjoint

```

Return `op`, wrapped in `NoAdjoint` when `route` is one.

ComposableRecurrences._rows_of

```julia
_rows_of(x) -> Any

```

Return the number of strata `x` has rows for, or `nothing` when it has no row per stratum.

ComposableRecurrences._safe_slope

```julia
_safe_slope(t) -> Any

```

Return the slope of the floored total at `t`: one above the floor, and zero at or below it.

ComposableRecurrences._safe_total

```julia
_safe_total(t) -> Any

```

Return total `t`, or its floor when `t` is less, as a `max` with no branch on its value.

ComposableRecurrences._scale_of

```julia
_scale_of(lin, ρ, L, at, n) -> Any

```

Return the log scale of the sums at rate `ρ` from the weights of the kernel of `lin`, zero where they do not overflow, as a value a tape recomputes. `n` is the number of strata of the history, or `nothing` for one series.

ComposableRecurrences._scaled

```julia
_scaled(lin, ρ, L) -> Any

```

Return whether the sums at rate `ρ` are taken scaled: when `exp(-ρ l)` could overflow, and always on a tape that replays them, where the rate at another point could need the scale.

ComposableRecurrences._scaled_power

```julia
_scaled_power(B) -> NTuple{4, Any}

```

Return `B` over the sum of its entries, its row and column sums and their largest change from `v` and `u`, those of a uniform matrix when left out.

ComposableRecurrences._scaled_sum

```julia
_scaled_sum(Cs, gs) -> Any

```

Return `Σ_r λ_r g_r` for scaled identity couplings `Cs` and vector kernels `gs`, each kernel zero past its end.

ComposableRecurrences._scratch

```julia
_scratch(
    x,
    ::Type,
    L
) -> ComposableRecurrences._SurvivalScratch
_scratch(
    x,
    ::Type,
    L,
    B
) -> ComposableRecurrences._SurvivalScratch

```

Return the scratch that the `Survival`s and lag maps in `x` fill for a block of `B` cohorts and `L` lags, or `nothing` when there are none.

ComposableRecurrences._segment

```julia
_segment(p::ComposableRecurrences._Piecewise, t) -> Any

```

Return the segment of time `t`: the last whose start is at or before `t`, the first for a time before 1.

ComposableRecurrences._segment_of

```julia
_segment_of(s, t) -> Any

```

Return the index of the last start in `s` at or before `t`, or 1 when none is.

ComposableRecurrences._separate

```julia
_separate(
    _::PerStratum{<:Matrix},
    _::Union{LinearAlgebra.Diagonal{<:Number, <:Vector}, LinearAlgebra.UniformScaling},
    gain
) -> Bool

```

Return whether a call is for strata on host arrays that do not mix, with one set of weights or one for each stratum, which `growth` solves one by one.

ComposableRecurrences._set_weight!

```julia
_set_weight!(K::AbstractMatrix, v, k, i, τ)

```

Set the weight on lag index `i` of cohort `τ` in weights array `K`, for stratum `k` where it has a strata axis, to `v`.

ComposableRecurrences._settled

```julia
_settled(Δ::Number, ρ::Number) -> Any

```

Return whether the Newton step `Δ` from `ρ` is within the tolerance, in every entry for arrays.

ComposableRecurrences._skip

```julia
_skip(i, l, st)

```

Do nothing, as the callback of a walk that only records.

ComposableRecurrences._solvable

```julia
_solvable(x::Number) -> Any

```

Return whether `x`, or every entry of it, is positive and finite, the values for which a rate exists.

ComposableRecurrences._split_index

```julia
_split_index(i, m) -> Tuple{Any, Any}

```

Return the row and column of linear index `i` in a matrix of `m` rows.

ComposableRecurrences._split_rows

```julia
_split_rows(
    _::ComposableRecurrences._SplitRows{S},
    Y
) -> Tuple

```

Return the rows of `Y` as a tuple of `S` vectors.

ComposableRecurrences._stack

```julia
_stack(_::Type{V}, get, ps, sz) -> Any

```

Return the values `get(p)`, each of size `sz`, copied into the slices of one zeroed array on their device.

ComposableRecurrences._stack_masses

```julia
_stack_masses(A, grid, origin) -> Any

```

Return the masses from lag `origin` of each delay in array `A` as one array, lags first and the axes of `A` after.

ComposableRecurrences._stack_rows

```julia
_stack_rows(xs::Tuple) -> Any

```

Return the series of the tuple `xs`, checked to share one length, stacked as the rows of a strata × time matrix.

ComposableRecurrences._stack_values

```julia
_stack_values(_::Type{<:Real}, get, ps) -> Any

```

Return the values `get(p)` of the pairs `ps` stacked along a new last axis, in the form the type `V` picks.

ComposableRecurrences._start_time

```julia
_start_time(p::Pair{<:Integer}) -> Integer

```

Return the start time of the change point `p`, an `ArgumentError` when it is not an integer.

ComposableRecurrences._start_times

```julia
_start_times(ps) -> Any

```

Return the start times of the change points `ps`.

ComposableRecurrences._strata_axis

```julia
_strata_axis(W::AbstractArray{<:Any, 3}) -> Any

```

Return the strata axis of a block of weights `W`.

ComposableRecurrences._strata_gain

```julia
_strata_gain(gain, at, ρ, S) -> Any

```

Return the gain of each of `S` strata at step `at`.

ComposableRecurrences._strata_lag_sums

```julia
_strata_lag_sums(k, ρ, S, s) -> Tuple{Any, Any}

```

Return the scaled `_lag_sums` of the kernel of each of `S` strata.

ComposableRecurrences._strata_mixed

```julia
_strata_mixed(K, gain, at, x, ρ) -> Any

```

Return the gain of each stratum times the coupling `K` applied to `x`.

ComposableRecurrences._strata_ragged

```julia
_strata_ragged(x)

```

Throw the `ArgumentError` for a per-stratum or pairwise kernel given as kernel columns.

ComposableRecurrences._stratified

```julia
_stratified(x) -> Any

```

Return whether coefficient `x` has a strata axis, fixed at compile time from its type.

```julia
_stratified(r::Recurrence, gain) -> Any

```

Return whether the gain, kernel or coupling has a row per stratum, as a `Val` read from the types.

ComposableRecurrences._stratified_rate

```julia
_stratified_rate(rate) -> Val{true}

```

Return whether `rate` has one value per stratum, as a `Val`.

ComposableRecurrences._stratified_type

```julia
_stratified_type(_::Type) -> Any

```

Return whether a coefficient of type `T` has a strata axis, whose count `_coef_strata` then gives, from the type alone so the kernel's shape infers.

ComposableRecurrences._survival_flat

```julia
_survival_flat(
    hazard,
    from
) -> ComposableRecurrences.Survival

```

Return the `Survival` rebuilt from its fields, as `constructorof` gives it.

ComposableRecurrences._survival_of

```julia
_survival_of(
    x::ComposableRecurrences.Increments{<:ComposableRecurrences.Derived{typeof(-), <:Tuple{Number, ComposableRecurrences.Survival}}}
) -> ComposableRecurrences.Survival

```

Return the survival that the masses `x` are of.

ComposableRecurrences._table_back!

```julia
_table_back!(X̄, Y, t̄, x, X, Ȳ, m, start)

```

Run the reverse pass of a table's convolution, adding into input mirror `X̄`, table mirror `t̄` and transposed product `Y`, each skipped when `nothing`.

ComposableRecurrences._table_back_through!

```julia
_table_back_through!(X̄, Y, c̄, c, X, Ȳ, m, start)

```

Take the kernel's mirror `c̄` to the table's mirror, then run the reverse pass of the table's convolution.

ComposableRecurrences._table_contributions

```julia
_table_contributions(wrap, K; start, stop) -> Any

```

The entries of the table `K` held by input time, as [`contributions`](/lib/public#ComposableRecurrences.contributions)`(K; start, stop)` gives them, from the convolution `wrap(c)`. `wrap = identity` takes the rule of `c`, and `wrap = NoAdjoint` takes plain AD of the same convolution.

**Arguments**
- `wrap`: applied to the convolution of the table, `identity` or [`ComposableRecurrences.NoAdjoint`](/lib/public#ComposableRecurrences.NoAdjoint).

- `K`: the table, `L × n` or `S × L × n` for `S` strata, lag 0 first.

**Keyword Arguments**
- `start`: the first input time kept.

- `stop`: the last time a term may be reported, or `nothing` for `n`.

ComposableRecurrences._table_convolve!

```julia
_table_convolve!(Y, x, X, m, start) -> Any

```

Add the convolution of input rows `X`, from row `m`, with lag map `x` of a weights table into `Y`, whose rows are the times from `start`, and return `Y`.

ComposableRecurrences._table_covers

```julia
_table_covers(K, stop) -> Any

```

The table `K` with zero columns after its last input time up to `stop`, so its kernel covers the call's times.

**Arguments**
- `K`: an `L × n` or `S × L × n` table.

- `stop`: the last time of the call, or `nothing` for `n`.

ComposableRecurrences._table_entry

```julia
_table_entry(t::AbstractMatrix, k, i, τ) -> Any

```

Return the weight on lag index `i` of cohort `τ` in table `t`, for stratum `k` where the table has a strata axis.

ComposableRecurrences._table_group

```julia
_table_group(t::AbstractMatrix, ks, k0) -> Any

```

Return the strata of `ks` that group `k0` serves: all of them for a table of one stratum's weights, else `k0` alone.

ComposableRecurrences._table_groups

```julia
_table_groups(t::AbstractMatrix, ks) -> Base.OneTo{Int64}

```

Return the groups to loop over: one for a table of one stratum's weights, which serves every stratum, or each stratum of `ks` for a table with a stratum axis.

ComposableRecurrences._table_inputs

```julia
_table_inputs(
    K::AbstractMatrix
) -> Reactant.TracedRArray{Bool}

```

Inputs of one for each input time of the table `K`, one series per stratum.

**Arguments**
- `K`: an `L × n` or `S × L × n` table.

ComposableRecurrences._table_kernel

```julia
_table_kernel(K::AbstractMatrix) -> AbstractMatrix

```

The kernel weights of the table `K`: `K` itself, or `PerStratum(K)` for one table per stratum.

**Arguments**
- `K`: an `L × n` or `S × L × n` table.

ComposableRecurrences._table_mapped

```julia
_table_mapped(x) -> Bool

```

Return whether `x` is the increments of a table of a kernel's weights, or those normalised, which read the table in place.

ComposableRecurrences._table_mirror

```julia
_table_mirror(
    x̄,
    x::ComposableRecurrences.Increments{<:Union{TimeVarying{ComposableRecurrences.Primary, <:AbstractMatrix{<:Number}}, TimeVarying{ComposableRecurrences.Primary, <:AbstractArray{<:Number, 3}}}}
) -> Any

```

Return the table's mirror inside the mirror `x̄` of the kernel's lag maps.

ComposableRecurrences._table_of

```julia
_table_of(
    x::ComposableRecurrences.Increments{<:Union{TimeVarying{ComposableRecurrences.Primary, <:AbstractMatrix{<:Number}}, TimeVarying{ComposableRecurrences.Primary, <:AbstractArray{<:Number, 3}}}}
) -> Union{AbstractArray{<:Number, 3}, AbstractMatrix{<:Number}}

```

Return the table of weights inside lag map `x`.

ComposableRecurrences._table_scale

```julia
_table_scale(
    x::ComposableRecurrences.Increments{<:Union{TimeVarying{ComposableRecurrences.Primary, <:AbstractMatrix{<:Number}}, TimeVarying{ComposableRecurrences.Primary, <:AbstractArray{<:Number, 3}}}},
    t,
    k,
    τ,
    L
) -> Tuple{Any, Any}

```

Return the scale of cohort `τ`'s increments and the slope of its total's floor.

ComposableRecurrences._table_step

```julia
_table_step(t, k, i, τ) -> Any

```

Return the increment of table `t` on lag index `i > 1`.

ComposableRecurrences._tail_mirrors

```julia
_tail_mirrors(_::Nothing)

```

Return the argument mirrors `ā` after the first, or `nothing` when there are none.

ComposableRecurrences._time

```julia
_time(
    _::TimeVarying{ComposableRecurrences.Primary},
    τ,
    l
) -> Any

```

Return the time a coefficient is read at for lag `l` of cohort `τ`: the cohort's own time, or the time the weight lands.

ComposableRecurrences._time_length

```julia
_time_length(x) -> Any

```

Return the length over time of an array, or `nothing` for anything else.

ComposableRecurrences._time_slice

```julia
_time_slice(A::AbstractVector, w) -> Any

```

Return the columns `w` of `A` along its last axis.

ComposableRecurrences._transposed_back!

```julia
_transposed_back!(ex, Ā, k̄, kernel, Z̄, A, o, start)

```

Compute the series' cotangent `Ā` from the convolution's forward body, then the kernel's `k̄` from its reverse body.

ComposableRecurrences._transposed_rows

```julia
_transposed_rows(kernel, last, stop) -> Any

```

Return the rows the bodies fill and read for the outputs, past `stop` for most kernels.

ComposableRecurrences._transposed_split!

```julia
_transposed_split!(ex, Ā, k̄, kernel, Z̄, A, o, start)

```

Compute the series' cotangent and then the kernel's in two separate passes.

ComposableRecurrences._uniform

```julia
_uniform(tol, S) -> Any

```

Return a vector of `S` entries `1 / S` in the type of `tol`.

ComposableRecurrences._unit

```julia
_unit(_::Val{false}, lin, gain) -> Any

```

Return the profile of strata that do not mix: one for a series, one per stratum.

ComposableRecurrences._unscale

```julia
_unscale(x, _::Nothing) -> Any

```

Return `x` as `M(ρ)`, `M(ρ) v` or `-M'(ρ) v` of the true size from the one scaled by `exp(-s)`.

ComposableRecurrences._value

```julia
_value(x::Real, sc, k, i, τ, l, b) -> Real

```

Return the value of coefficient `x` on lag index `i` (lag `l`) of cohort `τ` in stratum `k`, reading entry `b` of the block's scratch `sc` where it needs.

ComposableRecurrences._value_type

```julia
_value_type(_::Type{<:Pair{<:Any, V}}) -> Any

```

Return the value type of a `Pair` type.

ComposableRecurrences._values_at

```julia
_values_at(_::Tuple{}, _::Tuple{}, k, i, τ, l, b) -> Tuple{}

```

Return the values of arguments `a` at an entry, each with its scratch in `sc`.

ComposableRecurrences._values_eltype

```julia
_values_eltype(_::Type{V}, get, ps) -> Any

```

Return the eltype of the stacked values: that of `V` when concrete, else promoted over the values.

ComposableRecurrences._values_type

```julia
_values_type(_::Type{V}, get, ps) -> Any

```

Return the type that picks how the values `get(p)` stack: `V` when concrete, else the join of the values' own types, as for pairs typed `Pair{Int, Any}`.

ComposableRecurrences._walk

```julia
_walk(x, sc, st, k, i, τ, l) -> Tuple

```

Return the state at lag index `i` (lag `l`) of cohort `τ`, stratum `k`, from the state `st` at the lag before, inner `Survival`s first.

ComposableRecurrences._walk_args

```julia
_walk_args(
    _::Tuple{},
    _::Tuple{},
    _::Tuple{},
    k,
    i,
    τ,
    l
) -> Tuple{}

```

Return the states of arguments `a` at an entry, each from its state in `st`.

ComposableRecurrences._walk_back

```julia
_walk_back(x̄, x, sc, a, k, i, τ, l) -> Any

```

Return the carried cotangents at the lag index before `i`, from those `a` at `i`, adding to the mirror `x̄` on the way.

ComposableRecurrences._walk_back_args

```julia
_walk_back_args(
    ā,
    _::Tuple{},
    _::Tuple{},
    _::Tuple{},
    k,
    i,
    τ,
    l
) -> Tuple{}

```

Return the carried cotangents of arguments `x` one lag index back, each from its own in `a`.

ComposableRecurrences._walk_back_one!

```julia
_walk_back_one!(x̄, x, sc, K̄, k, τ, o, last)

```

Walk cohort `τ` of stratum `k` again, add its weights' cotangents, and walk it back.

ComposableRecurrences._walk_cohort!

```julia
_walk_cohort!(f, x, sc, k, τ, o, imax, _::Type{T})

```

Walk cohort `τ` from lag index 1 to `imax`, lags from `o`, for stratum `k`, calling `f(i, l, st)` with the state at each lag.

ComposableRecurrences._walk_cohort_back!

```julia
_walk_cohort_back!(x̄, x, sc, k, τ, o, imax, _::Type{T})

```

Walk back along cohort `τ`'s lags from `imax`, once the cotangents of its weights are added.

ComposableRecurrences._walk_column

```julia
_walk_column(sc, j) -> Any

```

Return the scratch of column `j` of `sc`.

ComposableRecurrences._walk_cotangent

```julia
_walk_cotangent(x, _::Type) -> Any

```

Return the starting cotangents carried back: each `Survival`'s, of its survival from the current lag on, and its hazard's, in the shape of the walk's state.

ComposableRecurrences._walk_fill!

```julia
_walk_fill!(
    K,
    kernel::TimeVarying{ComposableRecurrences.Primary, <:Union{ComposableRecurrences.LagMap, ComposableRecurrences.Derived, ComposableRecurrences.Survival}},
    o,
    last
) -> Tuple{Union{AbstractArray{<:Any, 3}, AbstractMatrix}, Any}
_walk_fill!(
    K,
    kernel::TimeVarying{ComposableRecurrences.Primary, <:Union{ComposableRecurrences.LagMap, ComposableRecurrences.Derived, ComposableRecurrences.Survival}},
    o,
    last,
    keep::Val
) -> Tuple{Union{AbstractArray{<:Any, 3}, AbstractMatrix}, Any}

```

Fill the weights `K` of `kernel` by walking each cohort's lags, and return them with the walk's scratch.

ComposableRecurrences._walk_groups

```julia
_walk_groups(x, ks) -> Any

```

Return the first stratum of each walk: one walk for all of `ks` when no `Survival` has strata, else one walk per stratum.

ComposableRecurrences._walk_hazard!

```julia
_walk_hazard!(sc, h, st, k, i, τ, l) -> Any

```

Return a `Survival`'s hazard at an entry, keeping its partials where `sc` holds them.

ComposableRecurrences._walk_index

```julia
_walk_index(sc, g, τ, n) -> Any

```

Return the column of group `g` and cohort `τ` when every walk is kept, else `1`.

ComposableRecurrences._walk_keeps

```julia
_walk_keeps(x, _::Val{keep}) -> Any

```

Return whether every walk of `x` is kept: when `keep` is true and `x` keeps its fill.

ComposableRecurrences._walk_kept

```julia
_walk_kept(sc) -> Bool

```

Return whether scratch `sc` keeps every cohort's walk.

ComposableRecurrences._walk_scratch

```julia
_walk_scratch(x, _::Type, dims, keep) -> Any

```

Return the scratch that the walks of coefficient `x` record into, its arrays of size `dims`, or `nothing` where `x` holds no `Survival` or lag map.

ComposableRecurrences._walk_state

```julia
_walk_state(x, _::Type) -> Any

```

Return the walk's starting state: each `Survival`'s survival at the current lag and its hazard's state, a tuple per `Derived`, `nothing` elsewhere.

ComposableRecurrences._walk_strata

```julia
_walk_strata(x, ks, k0) -> Any

```

Return the strata that the walk from stratum `k0` serves: all of `ks` when no `Survival` has strata, else `k0` alone.

ComposableRecurrences._walk_survival

```julia
_walk_survival(
    x::ComposableRecurrences.Survival,
    sc,
    st,
    k,
    i,
    τ,
    l
) -> Tuple{Tuple{Any, Any}, Any}

```

Return the state of survival `x` at an entry from that at the lag before, and the hazard there.

ComposableRecurrences._walk_total!

```julia
_walk_total!(
    x::ComposableRecurrences.Normalised,
    sc,
    k,
    τ,
    o,
    _::Type{T}
)

```

Walk the kernel inside `x` through all of cohort `τ`'s lags into `U`, and write its normalised weights into `W`.

ComposableRecurrences._walk_total_back!

```julia
_walk_total_back!(
    x̄,
    x::ComposableRecurrences.Normalised,
    sc,
    k,
    τ,
    o
)

```

Take the weight cotangents of `x` back through the map, then back along all of cohort `τ`'s lags of the kernel inside.

ComposableRecurrences._walk_value

```julia
_walk_value(x, st, k, i, τ, l) -> Any

```

Return the value of coefficient `x` at an entry, from the walk's state `st`.

ComposableRecurrences._walk_values

```julia
_walk_values(_::Tuple{}, _::Tuple{}, k, i, τ, l) -> Tuple{}

```

Return the values of arguments `a` at an entry, from their walk states `st`.

ComposableRecurrences._walk_weights_back!

```julia
_walk_weights_back!(
    x̄,
    kernel::TimeVarying{ComposableRecurrences.Primary, <:Union{ComposableRecurrences.LagMap, ComposableRecurrences.Derived, ComposableRecurrences.Survival}},
    K̄,
    o,
    last,
    sc
)

```

Take the cotangent `K̄` of the weights back to the coefficients' mirror `x̄`, walking each cohort again unless `sc` kept its walk.

ComposableRecurrences._walks_strata

```julia
_walks_strata(x) -> Any

```

Return whether a `Survival` in coefficient `x` has a strata axis, fixed at compile time from its type.

ComposableRecurrences._walks_strata_type

```julia
_walks_strata_type(_::Type) -> Any

```

Return whether a `Survival` in a coefficient of type `T` has a strata axis, from the type.

ComposableRecurrences._weights_array

```julia
_weights_array(_::Val{false}, _::Type{Tp}, ns, L, n) -> Any

```

Return a zero array of weights on `L` lags of `n` cohorts, with `ns` strata first when the first argument is `Val(true)`.

ComposableRecurrences._weights_back!

```julia
_weights_back!(
    _::Nothing,
    kernel::TimeVarying{ComposableRecurrences.Primary, <:Union{ComposableRecurrences.LagMap, ComposableRecurrences.Derived, ComposableRecurrences.Survival}},
    K̄,
    o,
    last,
    sc
)

```

Take the cotangent `K̄` of the weights of `kernel` back to the mirror `x̄` of its coefficients.

ComposableRecurrences._weights_cotangent

```julia
_weights_cotangent(_::Nothing, K)

```

Return the cotangent of the weights `K` to fill, or `nothing` when the kernel's mirror `x̄` is absent.

ComposableRecurrences._weights_strata

```julia
_weights_strata(K::AbstractMatrix) -> Base.OneTo{Int64}

```

Return the strata axis of weights array `K`, one stratum for a matrix.

ComposableRecurrences._window_before

```julia
_window_before(_::Nothing, v, prev) -> Any

```

Return the time before window `v`: before its start when given, else the end `prev` of the window before it, so consecutive windows start after that end.

ComposableRecurrences._window_sum_at!

```julia
_window_sum_at!(i, out, x, lo, hi, along, m)

```

Write into `out[i]` the sum of `x` over one window, with `along` true when time is the first dimension and `m` the rows of `out`.

ComposableRecurrences._window_sums

```julia
_window_sums(
    op::ComposableRecurrences._WindowSums,
    ,
    x::AbstractVecOrMat
) -> Any

```

Return the sums of `x` over the windows `lo`, `hi` along `op.dims`.

ComposableRecurrences._window_sums_back!

```julia
_window_sums_back!(
    x̄::AbstractVecOrMat,
    op::ComposableRecurrences._WindowSums,
    ,
    ȳ
) -> AbstractVecOrMat

```

Add each window's cotangent in `ȳ` to `x̄` at every time the window covers.

ComposableRecurrences._window_sums_back_at!

```julia
_window_sums_back_at!(j, x̄, ȳ, lo, hi, along, m)

```

Add to `x̄[j]` the cotangents of every window its time falls in, with `along` as in `_window_sum_at!` and `m` the rows of `x̄`.

ComposableRecurrences._windows

```julia
_windows(
    op::ComposableRecurrences._WindowSums
) -> NamedTuple{(:lo, :hi), <:Tuple{Any, Any}}

```

Return `(; lo, hi)`, window `v` covering times `lo[v] + 1` to `hi[v]`, empty when `hi[v] <= lo[v]`.

ComposableRecurrences.depth

```julia
depth(x) -> Int64

```

Return the number of past outputs `x` reads from a recurrence's buffer, before the current step.

A [`Recurrence`](/lib/public#ComposableRecurrences.Recurrence) keeps

$$D = \max\big(L,\ d(\text{kernel}),\ d(\text{coupling}),\
    d(M_1), \dots, d(M_m)\big)$$

past outputs per stratum, where $L$ is the kernel length, $d$ is `depth` and $M_1, \dots, M_m$ are the modifiers. The kernel reads the last $L$ of them; the deeper rows are kept for objects that read further back than the kernel. A [`ComposableRecurrences.State`](/lib/public#ComposableRecurrences.State) holds the last $D$ outputs, so a resumed call reads the same past. The default recurses by value through the fields of immutable structs, tuples and named tuples and takes the largest. Numbers, arrays, functions, mutable objects and operators (which keep their own buffers) read nothing, $d = 0$, so an object held inside an array or a mutable struct is not counted. Add a method for a type that reads the buffer.

**Arguments**
- `x`: any object, such as a modifier, coupling or kernel.

**Examples**

```julia
using ComposableRecurrences
CR = ComposableRecurrences
struct Window
    w::Int
end
CR.depth(x::Window) = x.w
x = (Window(5), (; a = Window(9), b = 1.0))
CR.depth(x), CR.depth(CR.Transform(clamp, 0.0, 1.0))

# output

(9, 0)
```

ComposableRecurrences.each!

```julia
each!(
    body,
    _::ComposableRecurrences.Serial,
    n,
    work,
    args...
)

```

```julia
each!(body, ex::Executor, n, work, args...)
```

Call `body(k, args...)` for every `k` in `1:n` with executor `ex`:

$$\operatorname{body}(k, \ldots) \quad \text{for } k = 1, \ldots, n,$$

where each index `k` is one [stratum](/lib/public#ComposableRecurrences.PerStratum) or one output time.

`body` must write only the slots it owns for index `k`, so the indices can run in any order or at the same time. A new executor type adds a method of `each!`. Returns `nothing`.

**Arguments**
- `body`: the per-index function, called as `body(k, args...)`.

- `ex`: the executor that runs the loop.

- `n`: the number of indices.

- `work`: an estimate of the loop's total cost in inner operations, which an executor may use to run small loops in order; [`Serial`](/lib/public#ComposableRecurrences.Serial) ignores it.

- `args`: the arguments passed to every call of `body`.

**Examples**

```julia
using ComposableRecurrences
const CR = ComposableRecurrences
# Row sums of a matrix, one row per index.
rowsum!(k, y, A) = (y[k] = sum(view(A, k, :)); nothing)
A = [1.0 2.0; 3.0 4.0]
y = zeros(2)
CR.each!(rowsum!, CR.Serial(), 2, length(A), y, A)
y

# output

2-element Vector{Float64}:
 3.0
 7.0
```

ComposableRecurrences.forward

Run operator `op` over a whole call, returning `(y, cache)`.

This is the [`ComposableRecurrences.Run`](/lib/internals#ComposableRecurrences.Run) role: calling the operator lowers to `forward(op, Run(), args...; kwargs...)`. For inputs $u$ it computes

$$y = f_{\mathrm{op}}(u),$$

with $f_{\mathrm{op}}$ the operator's own maths, and `cache` holds what the reverse pass needs. Couplings and whole-step modifiers write their outputs in place through [`ComposableRecurrences.forward!`](/lib/public#ComposableRecurrences.forward!) instead.

**Arguments**
- `op`: the operator.

- `role`: `Run()`.

- `args`: the call's arguments.

**Examples**

```julia
using ComposableRecurrences
CR = ComposableRecurrences
y, cache = CR.forward(Convolution([0.5, 0.5]), CR.Run(), [1.0, 2.0, 3.0])
y

# output

3-element Vector{Float64}:
 0.5
 1.5
 2.5
```

ComposableRecurrences.ispointwise

```julia
ispointwise(m) -> Bool

```

Return whether modifier `m` acts on each stratum separately: whether its [`ComposableRecurrences.blocks`](/lib/public#ComposableRecurrences.blocks) is `(1, 1)`.

A pointwise modifier's step factorises over the $S$ [strata](/lib/public#ComposableRecurrences.PerStratum): at absolute time $t$, stratum $i$'s new value and state depend only on its own,

$$(v'_i, s'_i) = M_i(v_i, s_i, t), \qquad i = 1, \dots, S .$$

It follows from `blocks`, which is the trait to define.

**Arguments**
- `m`: the modifier.

**Examples**

```julia
using ComposableRecurrences
CR = ComposableRecurrences
CR.ispointwise(CR.Transform(clamp, 0.0, 1.0)), CR.ispointwise(nothing)

# output

(true, false)
```

ComposableRecurrences.param_eltype

```julia
param_eltype(x) -> Any

```

Return the element type the parameters of `x` contribute to an operator's buffer.

The buffer eltype is the float promotion of this over the kernel, coupling, modifiers, inputs and history,

$$T_{\mathrm{buf}} = \mathrm{float}\Big(\mathrm{promote}\big(E(\text{kernel}),
E(\text{coupling}), E(\text{modifiers}), E(\text{gain}), E(\text{add}),
E(\text{history})\big)\Big),$$

where $E$ is `param_eltype`, so a dual number or a Float32 anywhere sets it. The default recurses by value through fields, tuples and named tuples, so abstractly typed fields count; a `Real` gives its type and an array of reals its eltype. Add a method for a type whose parameters this does not reach.

**Arguments**
- `x`: any object, such as a modifier, coupling or kernel.

**Examples**

```julia
using ComposableRecurrences
struct Scale
    a
    extra::NamedTuple
end
ComposableRecurrences.param_eltype(Scale(1.0f0, (; b = 2)))

# output

Float32
```

Base.reverse

```julia
reverse(
    r::Recurrence
) -> ComposableRecurrences._Reversed{R} where R<:Recurrence

```

Return the recurrence `r` run backwards in time,

$$y_{s,i} = m\Big(\gamma_{s,i} \sum_j K_{ij}(s) \sum_{l=1}^{L} k_{l}\,
    y_{s+l,j} + a_{s,i}\Big),
\qquad s = t_1, t_1 - 1, \dots, t_0,$$

in the notation of [`Recurrence`](/lib/public#ComposableRecurrences.Recurrence), with $m$ its modifiers. It is `r` on the time axis $\tau = t_1 + 1 - s$, called as `reverse(r)(gain = 1; tail, add, start = 1, stop, record)`.

**Arguments**
- `gain`, `add`: as in a call of `r`, read at absolute time `s`.

**Keyword Arguments**
- `tail`: the outputs at times `stop + 1` to `stop + h`, in time order, length `h` or `S × h`; zeros when left out. A `Primary()` kernel has no column for those times and takes none.

- `start`, `stop`: the first and last times; `stop` defaults to the length of `gain` or `add`.

- `record`: [`ComposableRecurrences.Pressure()`](/lib/public#ComposableRecurrences.Pressure) and [`ComposableRecurrences.Trace()`](/lib/public#ComposableRecurrences.Trace), with their columns in time order. [`ComposableRecurrences.Resume()`](/lib/public#ComposableRecurrences.Resume) is an `ArgumentError`.

A [`TimeVarying`](/lib/public#ComposableRecurrences.TimeVarying) array in `r` is read at its columns `start:stop`. One given by change points or by a vector per time, or a kernel computed from coefficients, is an `ArgumentError`. A type of your own is rebuilt from its fields with `ConstructionBase.constructorof`.

**Examples**

```julia
using ComposableRecurrences
g = [0.6, 0.4]
R = [2.0, 1.0, 0.5, 1.0]
reverse(Recurrence(g))(R; add = R)

# output

4-element Vector{Float64}:
 4.896
 1.88
 0.8
 1.0
```

Base.transpose

```julia
transpose(
    c::Convolution
) -> ComposableRecurrences._TransposedConvolution

```

Return the transpose of the convolution `c`, also written `c'`: a sum that reads the series forward from each time rather than back from it,

$$z_{\sigma,i} = \sum_{l=0}^{L-1} k_{i,l}(\sigma)\, x_{\sigma+l,i},
\qquad \sigma = t_0, \dots, t_1,$$

for a [`ComposableRecurrences.Primary`](/lib/public#ComposableRecurrences.Primary) or fixed kernel, in the notation of [`Convolution`](/lib/public#ComposableRecurrences.Convolution): if `c` without a gain or add input computes $y = A u$, the transpose computes $z = A^\top x$. A [`ComposableRecurrences.Secondary`](/lib/public#ComposableRecurrences.Secondary) kernel (the default for a [`TimeVarying`](/lib/public#ComposableRecurrences.TimeVarying) kernel) weights $x_{\sigma+l,i}$ by $k_{i,l}(\sigma + l)$, the column of the time it reads. `c'` is the same operator, and the transpose of the transpose is `c`.

Called as `transpose(c)(x; tail = nothing, start = 1, stop)`, it covers the absolute times `start:stop`:
- `x`: the series, length `n` or `S × n`, read at absolute time `t`.

- `tail`: the series after `t = n`, oldest first (any length `m`, or `S × m`); later values are zero. A series extended by its last value is `tail = fill(x[end], L - 1)`.

- `start`: the first time; `1` by default.

- `stop`: the last time; `n` by default. It may pass `n + m`, where the series is zero, so an output that reads only those times is zero.

The output has the layout of `x` and length `stop - start + 1`. A `Primary()` kernel covers times up to `stop`, and any other `TimeVarying` kernel the last time it reads, `min(stop + L - 1, n + m)`.

It takes the direct method whatever the method of `c`.

With FillArrays loaded, a constant series (`Fill`, `Ones`) of a fixed kernel takes the cumulative sum of the kernel at the lags it still covers, in a time that follows the kernel and the series once and not their product; the constant series follows Jessica Cox's WrenOpt (JuliaBayes/Wren.jl).

**Examples**

```julia
using ComposableRecurrences
c = Convolution([0.5, 0.25, 0.25])
c'([1.0, 2.0, 4.0, 8.0])

# output

4-element Vector{Float64}:
 2.0
 4.0
 4.0
 4.0
```

ComposableRecurrences.uses_adjoint

```julia
uses_adjoint(piece, role) -> Bool

```

Return whether `piece` carries its own rule in `role`: a [`ComposableRecurrences.pullback!`](/lib/public#ComposableRecurrences.pullback!) method for that role.

For outputs $o = f(u, \theta)$ of the role, with inputs $u$ and parameters $\theta$, the adjoint computes the cotangents

$$\bar u = \Big(\frac{\partial o}{\partial u}\Big)^{\top} \bar o, \qquad
\bar\theta = \Big(\frac{\partial o}{\partial \theta}\Big)^{\top} \bar o$$

directly, where $\bar o$ is the gradient of a scalar loss with respect to $o$.

By default it is `true` for a modifier written as a pure [`ComposableRecurrences.step`](/lib/public#ComposableRecurrences.step) whose float fields are all parameters, and when `pullback!` has a method for the type of `piece` and `role` whose other arguments are untyped, so writing the method is enough. A modifier that steps every stratum at once, with a `forward!` for [`ComposableRecurrences.Init`](/lib/public#ComposableRecurrences.Init) needs a `pullback!` for it too. The lookup is read from the types, so the route costs nothing per call. A method with a typed `grads` or typed arguments is not found; declare `uses_adjoint(::T, role) = true` for such a type, which [`ComposableRecurrences.PieceInterface`](/lib/public#ComposableRecurrences.PieceInterface) checks. A method of `uses_adjoint` also overrides the default, for example when the adjoint covers only some values of a type. If it is `true` but no `pullback!` method fits the arguments, the reverse pass throws a `MethodError`. An operator uses its adjoint in [`ComposableRecurrences.Run`](/lib/internals#ComposableRecurrences.Run) when it has one. A [`Recurrence`](/lib/public#ComposableRecurrences.Recurrence) does when every float it holds is a `Float16`, `Float32` or `Float64` and each component is a pure [`ComposableRecurrences.step`](/lib/public#ComposableRecurrences.step) or has a `pullback!`.

**Arguments**
- `piece`: the operator, coupling, modifier or depletion form.

- `role`: the role.

**Examples**

```julia
using ComposableRecurrences
CR = ComposableRecurrences
CR.uses_adjoint(Recurrence([0.5, 0.5]), CR.Run())

# output

true
```

Base.vec

```julia
vec(state::ComposableRecurrences.State) -> Any

```

```julia
vec(state::State)
```

Return the outputs and the modifier states of `state` as one vector.

For a state after a call that ended at time $t_1$, with $S$ strata, $D$ outputs per stratum and $m$ modifiers,

$$x = \big(\, y_{t_1 - D + 1, 1}, \dots, y_{t_1, 1},\ \ \dots,\ \
y_{t_1 - D + 1, S}, \dots, y_{t_1, S},\ \
s^{(1)}_{t_1},\ \dots,\ s^{(m)}_{t_1} \,\big),$$

where $y_{t,i}$ is the output of stratum $i$ at time $t$ and $s^{(n)}_{t_1}$ the state of the $n$-th modifier.

**Arguments**
- `state`: a [`ComposableRecurrences.State`](/lib/public#ComposableRecurrences.State).

**Examples**

```julia
using ComposableRecurrences
CR = ComposableRecurrences
r = Recurrence([0.5, 0.5]; modifiers = (CR.Depletion(100.0),))
(; state) = r(1.5; history = [1.0, 2.0], stop = 1, record = CR.Resume())
x = vec(state)
again = CR.State(state, x)
length(state), round.(x; digits = 2), r(1.5; state = again, stop = 3) ≈
    r(1.5; state, stop = 3)

# output

(3, [2.0, 2.22, 97.78], true)
```
